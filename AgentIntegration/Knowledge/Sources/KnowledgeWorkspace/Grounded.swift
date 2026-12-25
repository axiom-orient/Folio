import Foundation
import PageIndex
import EvidenceIndex
import FolioKnowledgeApple
import KnowledgeCitations

public enum GroundingFailure: Error, Sendable {
    case inconsistentReference
    case unavailable(ASKEvidenceUnavailableReason)
}

extension KnowledgeReader {
    /// For an approved ASK workspace whose *original source paths* are readable.
    /// The host supplies the binding, never the hit. Presentation text is ignored.
    public func readGrounded(_ candidate: ASKEvidenceGroundedHit, binding: SourceBinding,
                             lines: ClosedRange<Int>, for purpose: EvidenceUse,
                             authorizeIndex: @Sendable () async throws -> Void)
        async throws -> LinkedCitation {
        let ref = candidate.reference
        let hit = candidate.hit
        guard workspace.workspaceID == binding.workspaceID else { throw CitationFailure.wrongSource }
        guard hit.sourceID.rawValue.utf8.elementsEqual(ref.sourceID.rawValue.utf8),
              hit.nodeID.utf8.elementsEqual(ref.nodeID.utf8),
              hit.sourceVersionChecksum == ref.sourceVersionChecksum,
              hit.range == ref.range else { throw GroundingFailure.inconsistentReference }
        let anchor = SourceAnchor(
            sourceID: ref.sourceID, sourceVersionChecksum: ref.sourceVersionChecksum,
            nodeID: ref.nodeID, sectionPath: hit.sectionPath, range: ref.range, snippet: "")
        let selection = try LineSelection(binding: binding, anchor: anchor, lines: lines)
        try Task.checkCancellation()
        try await authorizeIndex()
        try await authorize(selection, purpose)
        guard let active = try await index.get(sourceID: ref.sourceID) else {
            throw CitationFailure.staleSource
        }
        try selection.requireActive(active)
        try Task.checkCancellation()
        // Existing ASK code owns the length-prefixed digest of the *whole*
        // indexed node. It differs from each raw UTF-8 selection digest.
        let finder = ASKEvidenceIndex(store: index)
        switch try await finder.resolve(ref, freshnessRequirement: .currentSource) {
        case .unavailable(let reason): throw GroundingFailure.unavailable(reason)
        case .available(let content):
            let currentRows = active.excerpts.filter { ref.range.contains($0.index) }
                .sorted { $0.index < $1.index }
            guard content.reference == ref, content.sourceFreshness == .ok,
                  content.excerpts.elementsEqual(currentRows, by: { a, b in
                      a.index == b.index && a.content.utf8.elementsEqual(b.content.utf8)
                  }) else {
                throw GroundingFailure.inconsistentReference
            }
        }
        let linked = try await read(selection, for: purpose)
        guard let latest = try await index.get(sourceID: ref.sourceID), latest == active else {
            throw CitationFailure.changed
        }
        try await authorizeIndex()
        try await authorize(selection, purpose)
        try Task.checkCancellation()
        return linked
    }
}

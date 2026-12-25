import Foundation
import PageIndex
import FolioKnowledge
import FolioKnowledgeApple
import KnowledgeCitations

/// No ambient access. Each host checks its authenticated user, allowed ASK root,
/// matched Folio document and requested purpose. Revocation must throw.
public enum EvidenceUse: Sendable {
    case display
    case localEmbedding
    case localTextSelection, localDraft, prepareAdoption, applyAdoption
    case privateAgentRead
    /// The host grants a scan of this whole workspace and potential local
    /// projection / search-index updates, independently of the document scope.
    case refreshWorkspace
    /// May include other records, drafts and evidence in this document.
    case reviewDocumentExport
}

public struct KnowledgeReader: Sendable {
    let index: SourceIndexStore
    package let workspace: WikiWorkspace
    let authorize: @Sendable (LineSelection, EvidenceUse) async throws -> Void

    public init(index: SourceIndexStore, workspace: WikiWorkspace,
                authorize: @escaping @Sendable (LineSelection, EvidenceUse) async throws -> Void) {
        self.index = index
        self.workspace = workspace
        self.authorize = authorize
    }

    package func checkRefresh(_ selection: LineSelection, for purpose: EvidenceUse) async throws {
        try Task.checkCancellation()
        guard workspace.workspaceID == selection.binding.workspaceID else { throw CitationFailure.wrongSource }
        try await authorize(selection, .refreshWorkspace)
        try await authorize(selection, purpose)
        try Task.checkCancellation()
    }

    /// Check both ends. An archived anchor can still resolve even after the indexed
    /// document changes. A historical success must never stand in for a current one.
    public func read(_ selection: LineSelection, for purpose: EvidenceUse) async throws -> LinkedCitation {
        try Task.checkCancellation()
        guard workspace.workspaceID == selection.binding.workspaceID else { throw CitationFailure.wrongSource }
        try await authorize(selection, purpose)
        guard let active = try await index.get(sourceID: selection.binding.sourceID) else {
            throw CitationFailure.staleSource
        }
        try selection.requireActive(active)
        guard let resolved = try await index.resolve(anchor: selection.anchor) else {
            throw CitationFailure.unavailableAnchor
        }
        try Task.checkCancellation()
        let bytes = try await workspace.source(relativePath: selection.binding.relativePath)
        let linked = try LinkedCitation(selection: selection, active: active,
                                        resolved: resolved, original: bytes)
        // WikiWorkspace.read also checks conflict state, workspace identity,
        // current revision, section identity and original section digest.
        _ = try await workspace.read(linked.section)
        guard let current = try await index.get(sourceID: selection.binding.sourceID),
              current == active else { throw CitationFailure.changed }
        try await authorize(selection, purpose)
        try Task.checkCancellation()
        return linked
    }
}

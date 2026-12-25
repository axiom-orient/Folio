import Foundation
import FolioKnowledge
import PageIndex

/// Proof about one pair of supplied snapshots. It does not confer permission to
/// read a workspace later. Use KnowledgeReader for a fresh read of both sources.
public struct LinkedCitation: Sendable {
    public let selection: LineSelection
    public let section: WikiEvidenceReference
    public let range: WikiSourceRange
    public let quote: String
    public let quoteSHA256: String

    /// Neither the search snippet nor a generated summary is used as evidence.
    /// Pass the resolver result from the same ASK store as the active artifact.
    public init(selection: LineSelection, active: SourceIndexArtifact,
                resolved: ResolvedSourceAnchor, original: Data) throws {
        try selection.requireActive(active)
        guard selection.anchor == resolved.anchor else { throw CitationFailure.unavailableAnchor }
        let version = SourceIdentityFactory.makeVersion(data: original)
        guard version.checksum == active.version.checksum,
              version.contentLength == active.version.contentLength else {
            throw CitationFailure.staleSource
        }

        let binding = selection.binding
        let document = try WikiMarkdownParser.document(relativePath: binding.relativePath, bytes: original)
        guard document.id.utf8.elementsEqual(binding.documentID.utf8),
              document.revision == version.checksum else { throw CitationFailure.wrongSource }
        let fragment = try WikiMarkdownParser.excerpt(
            bytes: original, startLine: selection.lines.lowerBound, maximumLines: selection.lines.count)
        let span = fragment.range
        guard span.startLine == selection.lines.lowerBound, span.endLine == selection.lines.upperBound,
              !fragment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CitationFailure.invalidSelection
        }
        try WikiMarkdownParser.validate(range: span, bytes: original)
        let hits = document.sections.filter {
            $0.range.lowerBound <= span.lowerBound && span.upperBound <= $0.range.upperBound
                && $0.range.startLine <= span.startLine && span.endLine <= $0.range.endLine
        }
        guard hits.count == 1, let hit = hits.first else { throw CitationFailure.outsideOneSection }
        let ref = WikiEvidenceReference(workspaceID: binding.workspaceID, document: document, section: hit)
        _ = try ref.resolve(currentBytes: original)

        // ASK normalizes line separators. Use that only to compare the indexed
        // rows. The returned text, byte range and digest retain the exact bytes.
        let rows = resolved.excerpts.filter { selection.lines.contains($0.index) }
        let activeRows = active.excerpts.filter { selection.lines.contains($0.index) }
        let raw = try span.extract(from: original)
        guard raw.elementsEqual(fragment.text.utf8),
              rows.count == selection.lines.count, activeRows.count == rows.count else {
            throw CitationFailure.inconsistentLines
        }
        let compared = fragment.text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = compared.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count == rows.count + 1 && lines.last?.isEmpty == true { lines.removeLast() }
        guard lines.count == rows.count else { throw CitationFailure.inconsistentLines }
        for (offset, row) in rows.enumerated() {
            guard row.index == span.startLine + offset, activeRows[offset].index == row.index,
                  row.content.utf8.elementsEqual(activeRows[offset].content.utf8),
                  row.content.utf8.elementsEqual(lines[offset].utf8) else {
                throw CitationFailure.inconsistentLines
            }
        }
        self.selection = selection
        self.section = ref
        self.range = span
        self.quote = fragment.text
        self.quoteSHA256 = SourceDigest.sha256(raw)
    }
}

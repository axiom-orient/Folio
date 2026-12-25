import Foundation
import FolioKnowledge
import PageIndex

public enum CitationFailure: Error, Sendable, Equatable {
    case wrongSource, staleSource, unavailableAnchor, unsupportedRepresentation
    case invalidSelection, inconsistentLines, outsideOneSection, changed, incompleteExport
}

/// Identity chosen by the host, from a reviewed source mapping. Equal hashes alone
/// never authorize linking two different workspaces or two identical documents.
public struct SourceBinding: Sendable {
    public let sourceID: SourceID
    public let workspaceID: UUID
    public let documentID: String
    public let relativePath: String

    public init(sourceID: SourceID, workspaceID: UUID, documentID: String, relativePath: String) throws {
        guard !sourceID.rawValue.isEmpty, !documentID.isEmpty else { throw CitationFailure.wrongSource }
        self.relativePath = try WikiPath.validate(relativePath)
        self.sourceID = sourceID
        self.workspaceID = workspaceID
        self.documentID = documentID
    }
}

/// ASK's anchor names a complete node. A user may select a smaller range of
/// original Markdown lines. Never manufacture a PDF quote from a page number.
public struct LineSelection: Sendable {
    public let binding: SourceBinding
    public let anchor: SourceAnchor
    public let lines: ClosedRange<Int>

    public init(binding: SourceBinding, anchor: SourceAnchor, lines: ClosedRange<Int>) throws {
        guard binding.sourceID.rawValue.utf8.elementsEqual(anchor.sourceID.rawValue.utf8) else {
            throw CitationFailure.wrongSource
        }
        guard anchor.range.space == .line else { throw CitationFailure.unsupportedRepresentation }
        guard lines.lowerBound > 0, anchor.range.contains(lines.lowerBound), anchor.range.contains(lines.upperBound),
              lines.upperBound - lines.lowerBound < 80, !anchor.nodeID.isEmpty,
              !anchor.sourceVersionChecksum.isEmpty else {
            throw CitationFailure.invalidSelection
        }
        self.binding = binding
        self.anchor = anchor
        self.lines = lines
    }

    public func requireActive(_ artifact: SourceIndexArtifact) throws {
        guard artifact.document.sourceID.rawValue.utf8.elementsEqual(binding.sourceID.rawValue.utf8),
              artifact.version.checksum == anchor.sourceVersionChecksum else {
            throw CitationFailure.staleSource
        }
        guard artifact.document.type == .md, artifact.document.coordinateSpace == .line,
              artifact.extractionQuality == .digitalText else {
            throw CitationFailure.unsupportedRepresentation
        }
    }
}

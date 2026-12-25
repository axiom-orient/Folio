import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import KnowledgeCitations

/// A local, document-wide export. Treat both byte arrays as private material.
/// No file path, command, credential, adoption token or automatic delivery.
public struct DocumentReview: Sendable {
    public let graph: Data
    public let receipt: Data
    /// Pin through the requesting host. A digest supplied alongside untrusted
    /// input by that same input's author is not an authorization decision.
    public let receiptDigest: String
    public let diagnostics: [String]
    public let atomicSnapshot = false

    fileprivate init(graph: Data, receipt: Data, diagnostics: [String]) {
        self.graph = graph
        self.receipt = receipt
        self.receiptDigest = SourceDigest.sha256(receipt)
        self.diagnostics = diagnostics
    }
}

/// Cross-language v1. Field names deliberately match PKS adapters/folio/review/receipt.rs.
private struct Receipt: Encodable {
    let schema = "knowledge.review.v1"
    let workspace: String
    let document: String
    let source: String
    let node: String
    let sourceDigest: String
    let selectionDigest: String
    let exportDigest: String
    let firstLine: Int
    let lastLine: Int
    let startByte: Int
    let endByte: Int
}

extension KnowledgeReader {
    /// Only the host authorized for the *whole selected document* may call this.
    /// The graph can include drafts and additional quotations. A successful
    /// export need not contain an accepted claim matching the selected lines.
    public func prepareDocumentReview(_ selection: LineSelection) async throws -> DocumentReview {
        let before = try await read(selection, for: .reviewDocumentExport)
        try await checkRefresh(selection, for: .reviewDocumentExport)
        let export = try await workspace.exportKnowledgeGraphJSONLD(
            documentID: selection.binding.documentID, includePersonal: false, includeDerived: false)
        guard export.complete, export.omittedEvidenceIDs.isEmpty,
              export.fingerprint == SourceDigest.sha256(export.data) else {
            throw CitationFailure.incompleteExport
        }
        let after = try await read(selection, for: .reviewDocumentExport)
        guard before.section == after.section, before.range == after.range,
              before.quoteSHA256 == after.quoteSHA256 else { throw CitationFailure.changed }
        let receipt = Receipt(
            workspace: after.section.workspaceID.uuidString.lowercased(),
            document: after.section.documentID,
            source: selection.binding.sourceID.rawValue, node: selection.anchor.nodeID,
            sourceDigest: after.section.sourceRevision, selectionDigest: after.quoteSHA256,
            exportDigest: export.fingerprint, firstLine: after.range.startLine,
            lastLine: after.range.endLine, startByte: after.range.lowerBound,
            endByte: after.range.upperBound)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(receipt)
        guard data.count <= 65_536 else { throw CitationFailure.incompleteExport }
        try await checkRefresh(selection, for: .reviewDocumentExport)
        return DocumentReview(graph: export.data, receipt: data, diagnostics: export.diagnostics)
    }
}

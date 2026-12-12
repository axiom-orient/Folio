import FolioOntology
import Foundation
import FolioKnowledge
import FolioKnowledgeApple

public struct FolioSourceDocument: Sendable {
  public let document: WikiDocument
  public let text: String
  public let derived: Bool
}

extension FolioSession {
  public func validateKnowledgeRelation(_ assertion: WikiKnowledgeAssertion, candidateProfile: OntologyProfile,
    expectedSchemaRevision: String?, expectedEndpointRevisions: [String: String]) async throws -> WikiKnowledgeGraphReview {
    try await withWorkspaceRead { try await $0.validateKnowledgeRelation(assertion, candidateProfile: candidateProfile,
      expectedSchemaRevision: expectedSchemaRevision, expectedEndpointRevisions: expectedEndpointRevisions) }
  }
  public func currentWorkspace() async throws -> WikiSnapshot { try await withWorkspaceRead { try await $0.refresh() } }
  public func libraryEntries() async throws -> [WikiLibraryEntry] { try await withWorkspaceRead { try await $0.libraryEntries() } }
  public func trashEntries() async throws -> [WikiTrashEntry] { try await withWorkspaceRead { try await $0.trashEntries() } }

  public func sourceDocument(id: String) async throws -> FolioSourceDocument {
    try await withWorkspaceRead { workspace in
      let snapshot = try await workspace.refresh()
      guard let document = snapshot.documents.first(where: { $0.id == id }) else { throw FolioError.noDocument }
      let bytes = try await workspace.source(relativePath: document.relativePath)
      guard SourceDigest.sha256(bytes) == document.revision, let text = String(data: bytes, encoding: .utf8) else { throw FolioError.changedSource }
      return .init(document: document, text: text, derived: try WikiMarkdownParser.isDerivedKnowledgeNote(bytes: bytes))
    }
  }

  public func prepareSourceEdit(path: String, expectedRevision: String?, text: String, operationID: UUID) async throws -> WikiPreparedEdit {
    try await withWorkspaceRead { workspace in
      if let expectedRevision { return try await workspace.prepareRawSave(relativePath: path, expectedRevision: expectedRevision, replacement: text, operationID: operationID) }
      let bytes = try WikiMarkdownEditor.addingStableID(bytes: Data(text.utf8), id: operationID.uuidString.lowercased())
      guard bytes.count <= 256 * 1024 else { throw WikiError.invalidSource("문서 ID를 포함한 Markdown은 256 KiB 이하여야 합니다.") }
      return try await workspace.prepareEdit(relativePath: path, expectedRevision: nil, range: nil,
        replacement: String(decoding: bytes, as: UTF8.self), operationID: operationID)
    }
  }
  public func prepareDocumentMetadata(path: String, expectedRevision: String, title: String, tags: [String], operationID: UUID) async throws -> WikiPreparedEdit {
    try await withWorkspaceRead { try await $0.prepareMetadataEdit(relativePath: path, expectedRevision: expectedRevision, title: title, tags: tags, operationID: operationID) }
  }
  public func executeSourceEdit(_ plan: WikiPreparedEdit) async throws -> WikiWriteReceipt {
    try await withWorkspaceWrite { try await $0.execute(plan) }
  }
  public func sourceOperationStatus(_ operationID: UUID) async throws -> WikiOperationStatus {
    try await withWorkspaceRead { try await $0.operationStatus(operationID) }
  }
  public func performFileOperation(_ operation: WikiFileOperation, expectedRevision: String?, operationID: UUID) async throws -> WikiFileChange {
    try await withWorkspaceWrite { try await $0.performFileOperation(operation, expectedRevision: expectedRevision, operationID: operationID) }
  }
  public func previewFileOperation(_ operation: WikiFileOperation, expectedRevision: String?, operationID: UUID) async throws -> WikiFileChange {
    try await withWorkspaceRead { try await $0.previewFileOperation(operation, expectedRevision: expectedRevision, operationID: operationID) }
  }
  public func fileOperationStatus(_ operation: WikiFileOperation, expectedRevision: String?, operationID: UUID) async throws -> WikiFileCommandStatus {
    try await withWorkspaceRead { try await $0.fileOperationStatus(operation, expectedRevision: expectedRevision, operationID: operationID) }
  }
  public func fileOperationReceipt(operationID: UUID) async throws -> WikiFileCommandStatus {
    try await withWorkspaceRead { try await $0.fileOperationReceipt(operationID: operationID) }
  }
  public func prepareMarkdownImport(fromSelectedURL url: URL, operationID: UUID, destinationPath: String? = nil, recordID: String? = nil) async throws -> WikiPreparedEdit {
    try await withWorkspaceRead { try await $0.prepareMarkdownImport(fromSelectedURL: url, operationID: operationID,
      destinationPath: destinationPath, recordID: recordID) }
  }
  public func importAttachment(fromSelectedURL url: URL, operationID: UUID) async throws -> WikiAttachmentImport {
    try await withWorkspaceWrite { try await $0.importAttachment(fromSelectedURL: url, operationID: operationID) }
  }
  public func observedAttachmentImport(_ operationID: UUID) async throws -> WikiAttachmentImport? {
    try await withWorkspaceRead { try await $0.observedAttachmentImport(operationID) }
  }
  public func hasAttachmentImportIntent(_ operationID: UUID) async throws -> Bool {
    try await withWorkspaceRead { try await $0.hasAttachmentImportIntent(operationID) }
  }
  public func prepareAttachmentNote(_ record: WikiAttachmentImport) async throws -> WikiPreparedEdit {
    try await withWorkspaceRead { workspace in
      try await workspace.verifyAttachmentImport(record)
      let link = try WikiPath.linkFromNotesDirectory(to: record.relativePath)
      let source = WikiAttachmentImport.noteSource(id: record.noteID, filename: record.filename, link: link)
      return try await workspace.prepareEdit(relativePath: record.notePath, expectedRevision: nil, range: nil, replacement: source, operationID: record.id)
    }
  }
  public func finishAttachmentImport(_ record: WikiAttachmentImport, receipt: WikiWriteReceipt) async throws {
    try await withWorkspaceWrite { try await $0.finishAttachmentImport(record, noteReceipt: receipt) }
  }
  public func exportMarkdown(path: String, expectedRevision: String) async throws -> URL {
    try await withWorkspaceRead { try await $0.exportMarkdown(relativePath: path, expectedRevision: expectedRevision) }
  }
  public func exportSourceArchive() async throws -> URL { try await withWorkspaceRead { try await $0.exportSourceArchive() } }
}

import Foundation
import FolioKnowledgeApple

extension FolioSession {
  public func originals() async throws -> [WikiOriginalDocument] {
    try await withWorkspaceRead { try WikiOriginalLibrary.documents(at: $0.root) }
  }

  public func originalBytes(documentID: UUID, version: Int) async throws -> Data {
    try await withWorkspaceRead { try WikiOriginalLibrary.original(at: $0.root, documentID: documentID, version: version) }
  }

  public func prepareOriginalImport(bytes: Data, filename: String, operationID: UUID,
    documentID: UUID? = nil, expectedVersion: Int? = nil) async throws -> WikiPreparedOriginal {
    try await withWorkspaceRead { workspace in
      let plan = try WikiOriginalLibrary.prepare(at: workspace.root, bytes: bytes, filename: filename,
        operationID: operationID, documentID: documentID, expectedVersion: expectedVersion)
      guard plan.workspaceID == workspace.workspaceID else { throw FolioError.changedSource }
      return plan
    }
  }

  /// The exact review and approval-derived key reach Folio's canonical writer.
  public func executeOriginalImport(_ plan: WikiPreparedOriginal, idempotencyKey: String) async throws -> WikiOriginalReceipt {
    try await withWorkspaceWrite { try await $0.executeOriginalImport(plan, idempotencyKey: idempotencyKey) }
  }

  public func executeSourceEdit(_ plan: WikiPreparedEdit, idempotencyKey: String) async throws -> WikiWriteReceipt {
    try await withWorkspaceWrite { try await $0.execute(plan, idempotencyKey: idempotencyKey) }
  }
}

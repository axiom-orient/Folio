import Foundation
import FolioKnowledgeApple

extension FolioSession {
  /// The exact review and approval-derived key reach Folio's canonical writer.
  public func executeOriginalImport(_ plan: WikiPreparedOriginal, idempotencyKey: String) async throws -> WikiOriginalReceipt {
    try await withWorkspaceWrite { try await $0.executeOriginalImport(plan, idempotencyKey: idempotencyKey) }
  }

  public func executeSourceEdit(_ plan: WikiPreparedEdit, idempotencyKey: String) async throws -> WikiWriteReceipt {
    try await withWorkspaceWrite { try await $0.execute(plan, idempotencyKey: idempotencyKey) }
  }
}

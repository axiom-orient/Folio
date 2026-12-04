import Foundation
import FolioKnowledge

public struct WikiPreparedEdit: Encodable, Sendable {
  public let operationID: UUID
  public let workspaceID: UUID
  public let workspaceRevision: String
  public let relativePath: String
  public let expectedRevision: String?
  public let resultRevision: String
  public let replacementBytes: Data
  public let before: String
  public let after: String
}

extension WikiPreparedEdit {
  /// Only package-owned recovery may restore a preview. Execution still checks
  /// the original workspace, operation ledger, exact result and source CAS.
  package init(checkpoint: Data) throws {
    struct Stored: Decodable {
      let operationID: UUID; let workspaceID: UUID; let workspaceRevision: String
      let relativePath: String; let expectedRevision: String?; let resultRevision: String
      let replacementBytes: Data; let before: String; let after: String
    }
    guard checkpoint.count <= 2 * 1024 * 1024 else { throw WikiError.changedSource }
    let value = try JSONDecoder().decode(Stored.self, from: checkpoint)
    guard try WikiPath.validate(value.relativePath) == value.relativePath,
      value.after.utf8.elementsEqual(value.replacementBytes),
      SourceDigest.sha256(value.replacementBytes) == value.resultRevision,
      value.expectedRevision.map({ SourceDigest.sha256(value.before) == $0 }) ?? value.before.isEmpty else {
      throw WikiError.changedSource
    }
    self.operationID = value.operationID; self.workspaceID = value.workspaceID
    self.workspaceRevision = value.workspaceRevision; self.relativePath = value.relativePath
    self.expectedRevision = value.expectedRevision; self.resultRevision = value.resultRevision
    self.replacementBytes = value.replacementBytes; self.before = value.before; self.after = value.after
  }
}

public struct WikiWriteReceipt: Codable, Sendable {
  public let operationID: UUID
  public let relativePath: String
  public let previousRevision: String?
  public let sourceRevision: String
  public let idempotencyKeySHA256: String?
  public let projectionUpdated: Bool
  public let diagnostic: String?
  public init(operationID: UUID, relativePath: String, previousRevision: String?, sourceRevision: String,
    idempotencyKeySHA256: String? = nil, projectionUpdated: Bool, diagnostic: String?
  ) {
    self.operationID = operationID; self.relativePath = relativePath; self.previousRevision = previousRevision
    self.sourceRevision = sourceRevision; self.idempotencyKeySHA256 = idempotencyKeySHA256
    self.projectionUpdated = projectionUpdated; self.diagnostic = diagnostic
  }
}

public struct WikiOperationStatus: Codable, Sendable {
  public enum State: String, Codable, Sendable { case notObserved, uncertain, committed }
  public let operationID: UUID
  public let state: State
  public let receipt: WikiWriteReceipt?
}

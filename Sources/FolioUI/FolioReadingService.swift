import FolioKnowledge
import FolioKnowledgeApple
import Foundation

/// Additional input never becomes a citation.
public enum FolioReadingInput: Sendable {
  case text(String)
  case jpeg(Data)
}

/// Only the Folio adapter sees the workspace. It must check the grant before and after dispatch.
public protocol FolioReadingService: Sendable {
  var ownsLogin: Bool { get }
  func hasRegistration() async throws -> Bool
  func connect(allowRegistration: Bool, present: @MainActor @Sendable (URL) -> Void) async throws
    -> (email: String, models: [(id: String, name: String)])
  func disconnect() async throws
  func read(question: String, evidence: [WikiKnowledgeEvidence], in workspace: WikiWorkspace, modelID: String?,
    attachments: [FolioReadingInput],
    checkGrant: @escaping @Sendable () async throws -> Void) async throws
    -> (statement: String, citations: [(index: Int, quote: String)], producer: String, digest: String)
}

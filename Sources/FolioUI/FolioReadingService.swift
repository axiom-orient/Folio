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

/// Keep the selected source as the sole grant. Never send the saved interpretation
/// or turn a refutation, personal note or unresolved revision into supporting text.
extension WikiKnowledgeLookup {
  var readingCandidates: [WikiKnowledgeEvidence] {
    guard answer.concepts?.isAmbiguous != true else { return [] }
    var found = Set<String>()
    var result: [WikiKnowledgeEvidence] = []
    func include(_ item: WikiKnowledgeEvidence) {
      guard result.count < 10, found.insert(item.id).inserted else { return }
      result.append(item)
    }
    for item in answer.evidence { include(item) }
    for record in assertions?.records ?? [] where record.assertion.state == .accepted {
      let support = record.assertion.evidence.filter { $0.role == .support }
      let ids = Set(record.assertion.statement.citations.map(\.evidenceID))
      for item in support where ids.contains(item.evidence.id) { include(item.evidence) }
    }
    return result
  }
}

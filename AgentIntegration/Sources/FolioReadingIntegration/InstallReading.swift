import FolioUI
import Foundation

#if os(iOS) && !targetEnvironment(simulator) && !targetEnvironment(macCatalyst) && canImport(FolioReadingAgent)
import FolioKnowledge
import FolioKnowledgeApple
import FolioReadingAgent

// This optional integration is the only target that imports both independent packages.
extension FolioReadingAgent: @retroactive FolioReadingService {
  public func read(question: String, evidence: [WikiKnowledgeEvidence], in workspace: WikiWorkspace, modelID: String?,
    attachments: [FolioReadingInput],
    checkGrant: @escaping @Sendable () async throws -> Void) async throws
    -> (statement: String, citations: [(index: Int, quote: String)], producer: String, digest: String) {
    let route: Route = followsHost ? .host : modelID.map { .chatGPT(modelID: $0) } ?? .onDevice
    let result = try await ask(question: question, evidence: evidence.map { ($0.id, $0.text) }, route: route,
      attachments: attachments.map {
        switch $0 {
        case .text(let body): .text(body)
        case .jpeg(let data): .image(.init(mimeType: "image/jpeg", data: data))
        }
      }) {
      try await checkGrant()
      let verified = try await workspace.readKnowledgeEvidence(evidence)
      try await checkGrant()
      return verified
    }
    return (result.statement, result.citations, result.producer, result.digest)
  }
}

@MainActor public func installReading(in model: WikiAppModel, using reader: FolioReadingAgent) {
  model.makeReadingService = { reader }
}
#endif

@MainActor public func installReading(in model: WikiAppModel) {
  #if os(iOS) && !targetEnvironment(simulator) && !targetEnvironment(macCatalyst) && canImport(FolioReadingAgent)
  installReading(in: model, using: FolioReadingAgent())
  #endif
}

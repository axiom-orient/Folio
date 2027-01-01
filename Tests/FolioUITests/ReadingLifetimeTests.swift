#if os(macOS)
import Foundation
import Testing
import FolioKnowledge
import FolioKnowledgeApple
@testable import FolioUI

@MainActor @Suite(.timeLimit(.minutes(1))) struct ReadingLifetimeTests {
  @Test func personalResultKeepsItsMeaningAndRestoresTheWholeKnowledgeList() async throws {
    let f = try await KnowledgeNoteFixture()
    defer { f.cleanup() }
    let model = f.model
    do {
      let workspace = try #require(model.workspace)
      let query = "물안경 교체 예약"
      try #require(await model.savePersonalKnowledgeConcept(id: "pool", name: "수영장", aliases: ["수영 센터"],
        domain: "", definition: "", nodeKind: .concept))
      let topic = try await workspace.readKnowledgeConcept(id: "pool")
      try #require(await model.savePersonalKnowledgeAssertion(id: "plan", statement: query + " · 토요일 15시",
        conceptIDs: ["pool"], expectedConceptRevisions: ["pool": topic.revision]))
      let search = try await WikiKnowledgeQuery(workspace: workspace).lookup(query)
      #expect(search.readingCandidates.isEmpty && search.answer.evidence.isEmpty)
      let window = WikiWindowState(preferences: f.defaults)
      window.knowledgePath = [.concept("pool")]
      window.knowledgeFilter = .concept
      window.continueSearchInKnowledge(query)
      #expect(window.knowledgePath.isEmpty && window.destination == .knowledge && window.knowledgeFilter == .all)
      let page = try await workspace.knowledgeGraphNodes(query: window.knowledgeQuery, includePersonal: true)
      #expect(page.nodes.map(\.reference.recordID) == ["plan"])
      let context = try await workspace.knowledgeContext("수영 센터")
      #expect(context.currentClaims.map(\.id) == ["plan"])
      #expect(context.currentClaims.first?.statement.citations.isEmpty == true)
      try #require(await model.savePersonalKnowledgeConcept(id: "pool", name: "새 수영장", aliases: [],
        domain: "", definition: "", nodeKind: .concept, expectedRevision: topic.revision))
      #expect(!(await model.savePersonalKnowledgeAssertion(id: "stale", statement: "연결하면 안 됨",
        conceptIDs: ["pool"], expectedConceptRevisions: ["pool": topic.revision])))
      #expect(try await workspace.knowledgeGraphNodes(query: "연결하면 안 됨").nodes.isEmpty)
    } catch { await model.close(); throw error }
    await model.close()
  }

  @Test func repeatedSourceUseRetainsOnlyActiveGrants() async throws {
    let f = try await KnowledgeNoteFixture()
    defer { f.cleanup() }
    let original = try f.model.commandSource(defaultCloudContainerIdentifier: "unused")
    for _ in 0..<10 {
      let temporary = try f.model.commandSource(defaultCloudContainerIdentifier: "unused")
      temporary.access.revoke()
    }
    let last = try f.model.commandSource(defaultCloudContainerIdentifier: "unused")
    #expect(f.model.session.commandAdmissions.count == 2)
    #expect(f.model.session.commandAdmissions.first === original.access)
    #expect(f.model.session.commandAdmissions.last === last.access)
    await f.model.close()
    #expect(f.model.session.commandAdmissions.isEmpty)
  }

  @Test(arguments: ["clear", "stop", "replace", "complete", "wrong-quote"])
  func returningFromASlowReadCannotResurrectAPriorConversation(_ outcome: String) async throws {
    let f = try await KnowledgeNoteFixture()
    defer { f.cleanup() }
    do {
      let source = f.root.appending(path: "notes/pool.md")
      let contents = "---\nid: pool\n---\n# 토요일 수영\n토요일은 회원만 수영할 수 있습니다.\n"
      try Data(contents.utf8).write(to: source)
      await f.model.refresh()
      let reader = SlowReading(wrongQuote: outcome == "wrong-quote")
      let chat = FolioChat(model: f.model, reader: reader)
      chat.draft = "토요일"
      await chat.refreshPreview()
      try #require(chat.canSend && chat.previewedText?.contains("회원만") == true)
      chat.submit("다른 질문")
      #expect(!chat.busy)
      chat.submit("토요일", attachments: [.text("비회원도 가능")])
      try #require(chat.busy)
      for _ in 0..<80 where !(await reader.started) { try await Task.sleep(for: .milliseconds(15)) }
      try #require(await reader.started)
      switch outcome {
      case "clear": chat.clear(); chat.draft = "새 질문"
      case "stop": chat.stop()
      case "replace": await f.model.close(); chat.synchronizeWorkspace(); chat.draft = "다음 자료함"
      default: break
      }
      await reader.finish()
      for _ in 0..<80 where chat.busy { try await Task.sleep(for: .milliseconds(15)) }
      #expect(!chat.busy)
      #expect(chat.hasTurns == (outcome == "complete"))
      switch outcome {
      case "clear": #expect(chat.draft == "새 질문" && chat.previewedText == nil)
      case "replace": #expect(chat.draft == "다음 자료함" && !chat.canSend)
      case "complete": #expect(chat.draft.isEmpty && chat.revision == 2)
      default: #expect(chat.draft == "토요일")
      }
      #expect(await reader.calls == 1)
    } catch { await f.model.close(); throw error }
    await f.model.close()
  }
}

private actor SlowReading: FolioReadingService {
  nonisolated let ownsLogin = false
  private let wrongQuote: Bool
  private var pending: CheckedContinuation<Void, Never>?
  var started: Bool { pending != nil }
  private(set) var calls = 0
  init(wrongQuote: Bool) { self.wrongQuote = wrongQuote }
  func hasRegistration() async throws -> Bool { false }
  func connect(allowRegistration: Bool, present: @MainActor @Sendable (URL) -> Void) async throws
    -> (email: String, models: [(id: String, name: String)]) { throw CancellationError() }
  func disconnect() async throws {}
  func finish() { pending?.resume(); pending = nil }
  func read(question: String, evidence: [WikiKnowledgeEvidence], in workspace: WikiWorkspace, modelID: String?,
    attachments: [FolioReadingInput], checkGrant: @escaping @Sendable () async throws -> Void) async throws
    -> (statement: String, citations: [(index: Int, quote: String)], producer: String, digest: String) {
    try await checkGrant()
    calls += 1
    await withCheckedContinuation { pending = $0 }
    // Intentionally ignore cancellation to exercise the receiving host's final boundary.
    return ("모델의 해석", [(0, wrongQuote ? "비회원도 가능" : "회원만")], "controlled", "test")
  }
}
#endif

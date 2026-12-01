import Foundation
import Testing
import FolioKnowledge
@testable import FolioKnowledgeApple
@testable import FolioUI

@MainActor @Suite struct KnowledgeAssertionListTests {
  @Test func delayedSuccessAndSameQueryRefreshFailureCannotReplaceNewerKnowledge() async throws {
    let f = try await ListFixture(); defer { f.remove() }
    let list = FolioKnowledgeAssertionList()
    list.query = "First"
    let old = list.request
    let gate = ListReadGate()
    let pending = Task {
      await list.load(old) {
        let result = try await f.workspace.knowledgeAssertionInventory(query: old.query)
        await gate.hold()
        return result
      }
    }
    await gate.waitUntilEntered()
    list.query = "NoMatch"
    await list.load(list.request) { try await f.workspace.knowledgeAssertionInventory(query: "NoMatch") }
    await gate.release(); await pending.value
    #expect(list.records.isEmpty && list.emptyTitle == "일치하는 주장이 없습니다")

    list.query = "First"
    let beforeSave = list.request
    let failureGate = ListReadGate()
    let failed = Task {
      await list.load(beforeSave) {
        await failureGate.hold()
        throw WikiError.unavailable("Old read failed after a successful refresh")
      }
    }
    await failureGate.waitUntilEntered()
    list.refresh()
    #expect(list.request.query == beforeSave.query && list.request != beforeSave)
    await list.load(list.request) { try await f.workspace.knowledgeAssertionInventory(query: "First") }
    await failureGate.release(); await failed.value
    #expect(list.records.map(\.assertion.id) == ["saved"] && list.statusTitle == nil && list.diagnostics.isEmpty)
    #expect(try Data(contentsOf: f.source) == f.original)
    await f.workspace.close()
  }

  @Test func cancellationIgnoringReadCannotPublishAfterItsTaskIsCancelled() async throws {
    let f = try await ListFixture(); defer { f.remove() }
    let list = FolioKnowledgeAssertionList()
    let request = list.request
    let gate = ListReadGate()
    let pending = Task {
      await list.load(request) {
        let result = try await f.workspace.knowledgeAssertionInventory()
        await gate.hold() // Deliberately ignores cancellation, like a native read.
        return result
      }
    }
    await gate.waitUntilEntered(); pending.cancel()
    await gate.release(); await pending.value
    #expect(list.isLoading && list.records.isEmpty && list.emptyTitle == nil)
    list.refresh()
    await list.load(list.request) { try await f.workspace.knowledgeAssertionInventory() }
    #expect(!list.isLoading && list.records.count == 1)
    #expect(try Data(contentsOf: f.source) == f.original)
    await f.workspace.close()
  }

  @Test func sourceFailureAndPartialInventoryNeverClaimThatKnowledgeDoesNotExist() async throws {
    let f = try await ListFixture(); defer { f.remove() }
    let list = FolioKnowledgeAssertionList()
    await list.load(list.request) { try await f.workspace.knowledgeAssertionInventory() }
    #expect(list.records.count == 1)
    list.refresh()
    await list.load(list.request) { throw WikiError.unavailable("OCR unavailable") }
    #expect(list.statusTitle == "주장 목록을 확인하지 못했습니다.")
    #expect(list.records.isEmpty && list.emptyTitle == nil && !list.diagnostics.isEmpty)
    let changed = f.original + Data("\nSource changed by the test.\n".utf8)
    try changed.write(to: f.source)
    list.query = "First"
    await list.load(list.request) { try await f.workspace.knowledgeAssertionInventory(query: "First") }
    #expect(list.records.isEmpty && list.emptyTitle == nil && !list.diagnostics.isEmpty)
    #expect(list.statusTitle == "주장 목록을 모두 확인하지 못했습니다.")
    list.query = "NoMatch"
    await list.load(list.request) { try await f.workspace.knowledgeAssertionInventory(query: "NoMatch") }
    #expect(list.emptyTitle == "일치하는 주장이 없습니다" && list.statusTitle == nil)
    #expect(try Data(contentsOf: f.source) == changed)
    await f.workspace.close()
  }
}

private actor ListReadGate {
  private var entered = false
  private var entry: CheckedContinuation<Void, Never>?
  private var pending: CheckedContinuation<Void, Never>?
  func hold() async {
    await withCheckedContinuation { continuation in
      pending = continuation; entered = true; entry?.resume(); entry = nil
    }
  }
  func waitUntilEntered() async {
    if !entered { await withCheckedContinuation { entry = $0 } }
  }
  func release() { pending?.resume(); pending = nil }
}

private struct ListFixture {
  let directory: URL
  let workspace: WikiWorkspace
  let source: URL
  let original = Data("---\nid: source\n---\n# Material\nFirst recorded statement.\n".utf8)
  init() async throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("FolioAssertionList-" + UUID().uuidString)
    let root = directory.appendingPathComponent("source")
    try WikiWorkspace.create(at: root, name: "List state")
    source = root.appendingPathComponent("notes/source.md")
    try original.write(to: source)
    workspace = try WikiWorkspace(root: root, localStateDirectory: directory.appendingPathComponent("state"))
    let service = WikiSearchService(workspace: workspace, workspaceID: workspace.workspaceID)
    let quote = try #require(try await service.knowledgeAnswer("First").evidence.first)
    let claim = WikiKnowledgeAssertion(id: "saved", statement: .init(text: quote.text,
      citations: [.init(evidenceID: quote.id, quote: quote.text)]), evidence: [.init(evidence: quote)])
    let plan = try await workspace.prepareKnowledgeAssertion(claim, operationID: UUID())
    _ = try await workspace.executeKnowledgeAssertion(plan)
  }
  func remove() { try? FileManager.default.removeItem(at: directory) }
}

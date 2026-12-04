import Foundation
import Testing
import FolioKnowledge
import FolioKnowledgeApple
@testable import FolioCore

@MainActor
@Suite struct FolioKnowledgeToolStoreTests {
  @Test func checkpointsSurviveRestartButRejectAnotherScopeAndDamagedOrLinkedFiles() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FolioToolStore-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let id = UUID()
    let data = Data("{\"operation\":\"prepared\",\"recordID\":\"same-record\"}".utf8)
    let planURL = directory.appendingPathComponent("ToolPlans/" + id.uuidString.lowercased() + ".json")
    var store: FolioRecoveryStore? = try FolioRecoveryStore(directory: directory, scope: "first-scope")
    try #require(store).storeKnowledgeToolCheckpoint(data, id: id)
    let saved = try Data(contentsOf: planURL)
    store = nil

    store = try FolioRecoveryStore(directory: directory, scope: "first-scope")
    #expect(try #require(store).knowledgeToolCheckpoint(id) == data)
    #expect(try #require(store).knowledgeToolCheckpointIDs().ids == [id])
    var envelope = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
    envelope["digest"] = String(repeating: "0", count: 64)
    let corrupt = try JSONSerialization.data(withJSONObject: envelope)
    try corrupt.write(to: planURL)
    #expect(throws: FolioError.recoveryDamaged) { try #require(store).knowledgeToolCheckpoint(id) }
    #expect(throws: FolioError.recoveryDamaged) { try #require(store).storeKnowledgeToolCheckpoint(Data("replacement".utf8), id: id) }
    #expect(try Data(contentsOf: planURL) == corrupt)
    try saved.write(to: planURL)
    store = nil

    store = try FolioRecoveryStore(directory: directory, scope: "another-scope")
    #expect(throws: FolioError.recoveryDamaged) { try #require(store).knowledgeToolCheckpoint(id) }
    #expect(try Data(contentsOf: planURL) == saved)
    store = nil

    store = try FolioRecoveryStore(directory: directory, scope: "first-scope")
    let outside = directory.appendingPathComponent("outside.json")
    try saved.write(to: outside)
    try FileManager.default.removeItem(at: planURL)
    try FileManager.default.createSymbolicLink(at: planURL, withDestinationURL: outside)
    #expect(throws: FolioError.recoveryDamaged) { try #require(store).knowledgeToolCheckpoint(id) }
    #expect(throws: FolioError.recoveryDamaged) { try #require(store).knowledgeToolCheckpointIDs() }
    #expect(throws: FolioError.recoveryDamaged) { try #require(store).storeKnowledgeToolCheckpoint(nil, id: id) }
    #expect(try Data(contentsOf: outside) == saved)
    let plans = planURL.deletingLastPathComponent()
    try FileManager.default.removeItem(at: plans)
    let linkedDirectory = directory.appendingPathComponent("linked-plans")
    try FileManager.default.createDirectory(at: linkedDirectory, withIntermediateDirectories: false)
    try FileManager.default.createSymbolicLink(at: plans, withDestinationURL: linkedDirectory)
    #expect(throws: FolioError.recoveryDamaged) { try #require(store).storeKnowledgeToolCheckpoint(data, id: id) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: linkedDirectory.path).isEmpty)
  }

  @Test func checkpointBoundsPreserveTheLastPayloadAndLimitDiscovery() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FolioToolBounds-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try FolioRecoveryStore(directory: directory, scope: "scope")
    let originalID = UUID()
    let original = Data("keep this plan".utf8)
    try store.storeKnowledgeToolCheckpoint(original, id: originalID)
    #expect(throws: FolioError.recoveryDamaged) {
      try store.storeKnowledgeToolCheckpoint(Data(repeating: 1, count: 2 * 1024 * 1024 + 1), id: originalID)
    }
    #expect(try store.knowledgeToolCheckpoint(originalID) == original)
    for _ in 0..<100 { try store.storeKnowledgeToolCheckpoint(Data("{}".utf8), id: UUID()) }
    let page = try store.knowledgeToolCheckpointIDs()
    #expect(page.ids.count == 100 && !page.complete)
    try store.storeKnowledgeToolCheckpoint(nil, id: originalID)
    #expect(try store.knowledgeToolCheckpoint(originalID) == nil)
    #expect(try store.knowledgeToolCheckpointIDs().complete)

    let fullPayload = Data(repeating: 2, count: 2 * 1024 * 1024)
    for _ in 0..<5 { try store.storeKnowledgeToolCheckpoint(fullPayload, id: UUID()) }
    #expect(throws: FolioError.recoveryDamaged) { try store.storeKnowledgeToolCheckpoint(fullPayload, id: UUID()) }
    let retainedID = try #require(page.ids.first { $0 != originalID })
    #expect(try store.knowledgeToolCheckpoint(retainedID) != nil)
  }

  @Test func sessionContextAndRevocationGuardPlansWithoutRetainingAClosedLock() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FolioToolSession-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let root = directory.appendingPathComponent("source")
    try WikiWorkspace.create(at: root, name: "My knowledge")
    let source = Data("---\nid: source\n---\n# Source\nKeep the original.\n".utf8)
    try source.write(to: root.appendingPathComponent("notes/source.md"))
    let access = FolioSourceAccess()
    let configuration = try FolioConfiguration(stateDirectory: directory.appendingPathComponent("state"),
      namespace: "folio.tools.tests", sourceAccess: access)
    let session = FolioSession(configuration: configuration)
    #expect(throws: FolioError.noWorkspace) { try session.knowledgeTools() }
    try await session.openWorkspace(at: root)
    let tools = try session.knowledgeTools()
    let context = session.editingContextID
    let id = UUID()
    let payload = Data("same plan after restart".utf8)
    try session.storeKnowledgeToolCheckpoint(payload, id: id, contextID: context)
    #expect(try session.knowledgeToolCheckpoint(id, contextID: context) == payload)
    #expect(try await session.knowledgeToolSourceRevision(path: "notes/source.md", contextID: context) == SourceDigest.sha256(source))
    #expect(try await session.knowledgeToolSourceRevision(path: "notes/not-created.md", contextID: context) == nil)
    let linked = root.appendingPathComponent("notes/linked.md")
    try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: root.appendingPathComponent("notes/source.md"))
    await #expect(throws: (any Error).self) {
      try await session.knowledgeToolSourceRevision(path: "notes/linked.md", contextID: context)
    }
    try FileManager.default.removeItem(at: linked)
    try await session.close()
    #expect(throws: FolioError.changedSource) { try session.knowledgeToolCheckpoint(id, contextID: context) }

    let reopened = FolioSession(configuration: configuration)
    try await reopened.openWorkspace(at: root)
    withExtendedLifetime(tools) {}
    let nextContext = reopened.editingContextID
    #expect(try reopened.knowledgeToolCheckpoint(id, contextID: nextContext) == payload)
    access.revoke()
    #expect(throws: FolioError.accountUnavailable) { try reopened.knowledgeToolCheckpoint(id, contextID: nextContext) }
    #expect(throws: FolioError.accountUnavailable) { try reopened.storeKnowledgeToolCheckpoint(nil, id: id, contextID: nextContext) }
    #expect(throws: FolioError.accountUnavailable) { try reopened.knowledgeToolCheckpointIDs(contextID: nextContext) }
    await #expect(throws: FolioError.accountUnavailable) {
      try await reopened.knowledgeToolSourceRevision(path: "notes/not-created.md", contextID: nextContext)
    }
    #expect(try Data(contentsOf: root.appendingPathComponent("notes/source.md")) == source)
    try await reopened.close()
  }
}

import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import Testing
@testable import FolioUI

@Test @MainActor func knowledgeRecoveryResumesTheSameDraftAndSubmittedOperation() throws {
  let fixture = try KnowledgeRecoveryFixture()
  defer { fixture.cleanup() }
  let store = FolioDraftStore()
  try store.bind(fixture.repository)
  var draft = FolioKnowledgeDraft(kind: .relation)
  draft.subject = .init(kind: .concept, recordID: "recall")
  draft.target = .init(kind: .concept, recordID: "learning")
  draft.predicateID = "urn:folio:predicate:broader"
  draft.expectedRevisions = ["recall": String(repeating: "a", count: 64)]
  let submission = try fixture.submission(id: draft.id, requestIdentity: "reviewed-payload")
  try store.storeKnowledgeDraft(draft, for: "relation:concept:recall")
  try store.storeKnowledgeSubmission(submission, for: draft.id)
  store.detach()

  let resumed = FolioDraftStore()
  try resumed.bind(fixture.repository)
  #expect(try resumed.knowledgeDraft(for: "relation:concept:recall") == draft)
  let pending = try #require(try resumed.knowledgeSubmission(for: draft.id))
  #expect(pending.operationID == submission.operationID)
  #expect(pending.sourceRevision == submission.sourceRevision)
  #expect(pending.requestIdentity == "reviewed-payload")
  #expect(!pending.wasObserved)
  #expect(!FileManager.default.fileExists(atPath: fixture.base.appending(path: pending.path).path))

  // A document move clears document editor state, not an unrelated knowledge draft.
  resumed.clear()
  #expect(try resumed.knowledgeDraft(for: "relation:concept:recall") == draft)
  try resumed.removeKnowledgeDraft(for: "relation:concept:recall")
  #expect(try resumed.knowledgeDraft(for: "relation:concept:recall") == nil)
  #expect(try resumed.knowledgeSubmission(for: draft.id)?.operationID == submission.operationID)
}

@Test @MainActor func knowledgeRecoveryNeverCrossesAnAccountOrDetachedInputBoundary() throws {
  let fixture = try KnowledgeRecoveryFixture()
  defer { fixture.cleanup() }
  let id = fixture.workspaceID
  let location = WikiWorkspaceLocation.managedCloud(containerIdentifier: "iCloud.example", workspaceID: id)
  let first = try FolioDraftRepository.workspace(id, location: location, accountID: UUID(), directory: fixture.base)
  let second = try FolioDraftRepository.workspace(id, location: location, accountID: UUID(), directory: fixture.base)
  let store = FolioDraftStore()
  var draft = FolioKnowledgeDraft(kind: .concept); draft.name = "Private idea"
  try store.bind(first)
  try store.storeKnowledgeDraft(draft, for: "concept:new")
  let saved = try Data(contentsOf: first.knowledgeURL)
  store.stopPrivateInput()
  #expect(throws: (any Error).self) { try store.knowledgeDraft(for: "concept:new") }
  #expect(throws: (any Error).self) { try store.storeKnowledgeDraft(draft, for: "concept:new") }
  try store.bind(second)
  #expect(try store.knowledgeDraft(for: "concept:new") == nil)
  #expect(try store.knowledgeSubmission(for: draft.id) == nil)
  store.detach()
  #expect(throws: (any Error).self) { try store.removeKnowledgeDraft(for: "concept:new") }
  #expect(try Data(contentsOf: first.knowledgeURL) == saved)
  try store.bind(first)
  #expect(try store.knowledgeDraft(for: "concept:new")?.name == "Private idea")
}

@Test @MainActor func damagedOrFutureKnowledgeRecoveryBlocksInputWithoutReplacingFiles() throws {
  let fixture = try KnowledgeRecoveryFixture()
  defer { fixture.cleanup() }
  let old = FolioDraft(path: "notes/original.md", text: "private edit", original: "original", revision: "revision")
  try fixture.repository.write(["document": old])
  let documentBytes = try Data(contentsOf: fixture.repository.url)
  let invalid = ["not JSON", "{\"version\":2,\"drafts\":{},\"submissions\":{}}",
    "{\"version\":1,\"drafts\":{},\"submissions\":{},\"future\":true}"]
  for text in invalid {
    let bytes = Data(text.utf8)
    try bytes.write(to: fixture.repository.knowledgeURL)
    let store = FolioDraftStore()
    #expect(throws: (any Error).self) { try store.bind(fixture.repository) }
    #expect(!store.acceptsPrivateInput && !store.isBound)
    #expect(throws: (any Error).self) { try store.storeKnowledgeDraft(.init(kind: .concept), for: "concept:new") }
    #expect(try Data(contentsOf: fixture.repository.knowledgeURL) == bytes)
    #expect(try Data(contentsOf: fixture.repository.url) == documentBytes)
  }
}

@Test @MainActor func failedKnowledgeCheckpointKeepsTheLastDraftAndPendingOperation() throws {
  let fixture = try KnowledgeRecoveryFixture()
  defer { fixture.cleanup() }
  let store = FolioDraftStore()
  try store.bind(fixture.repository)
  var draft = FolioKnowledgeDraft(kind: .concept); draft.name = "Safe draft"
  try store.storeKnowledgeDraft(draft, for: "concept:new")
  let submission = try fixture.submission(id: draft.id)
  try store.storeKnowledgeSubmission(submission, for: draft.id)
  let bytes = try Data(contentsOf: fixture.repository.knowledgeURL)
  var tooLarge = draft; tooLarge.definition = String(repeating: "x", count: FolioDraftRepository.maximumBytes)
  #expect(throws: (any Error).self) { try store.storeKnowledgeDraft(tooLarge, for: "concept:new") }
  #expect(try store.knowledgeDraft(for: "concept:new") == draft)
  #expect(try store.knowledgeSubmission(for: draft.id)?.operationID == submission.operationID)
  #expect(try Data(contentsOf: fixture.repository.knowledgeURL) == bytes)
}

private struct KnowledgeRecoveryFixture {
  let base: URL
  let workspaceID = UUID()
  let repository: FolioDraftRepository
  init() throws {
    base = FileManager.default.temporaryDirectory.appending(path: "FolioKnowledgeRecovery-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    repository = try .workspace(workspaceID, location: .localManaged(workspaceID: workspaceID), directory: base)
  }
  func cleanup() { try? FileManager.default.removeItem(at: base) }
  func submission(id: String, requestIdentity: String? = nil) throws -> FolioSubmittedDocument {
    var fields: [String: Any] = ["id": id, "workspaceID": workspaceID.uuidString, "sourceRoot": base.absoluteString,
      "path": "notes/" + id + ".md", "operationID": UUID().uuidString,
      "sourceRevision": String(repeating: "a", count: 64), "wasObserved": false]
    if let requestIdentity { fields["requestIdentity"] = requestIdentity }
    return try JSONDecoder().decode(FolioSubmittedDocument.self, from: JSONSerialization.data(withJSONObject: fields))
  }
}

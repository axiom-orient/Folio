import FolioOntology
import Foundation
import Testing
import FolioKnowledge
import FolioKnowledgeApple
@testable import FolioCore

@MainActor @Suite struct FolioKnowledgeToolsTests {
  @Test func emptyDefinitionClearsAndInvalidInitialRelationHasNoProfileEffect() async throws {
    let f = try ToolFixture(); defer { f.remove() }
    let session = try await f.open()
    let tools = try session.knowledgeTools(access: .readWrite)
    let created = try await object(tools, "folio_prepare", ["action": "concept", "name": "내 개념", "definition": "지울 정의"])
    _ = try await object(tools, "folio_execute", ["planID": created["planID"]!])
    let ref = try #require(created["node"] as? [String: String])
    let node = try await session.knowledgeGraphNode(.init(kind: .concept, recordID: ref["recordID"]!))
    let cleared = try await object(tools, "folio_prepare", ["action": "concept", "node": ref, "expectedRevision": node.revision, "name": "내 개념", "definition": ""])
    _ = try await object(tools, "folio_execute", ["planID": cleared["planID"]!])
    let current = try await session.readKnowledgeConcept(id: ref["recordID"]!)
    #expect(current.concept.definition == nil)
    let before = try FileManager.default.contentsOfDirectory(atPath: f.root.path).sorted()
    let invalid = try await tools.call("folio_prepare", argumentsJSON: encode(["action": "relation", "subject": ref, "object": ref,
      "predicateID": "urn:folio:predicate:broader"]))
    #expect(invalid.isError && invalid.exitCode == 2)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.root.path).sorted() == before)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("_ontology.md").path))
    let invalidBody = try #require(JSONSerialization.jsonObject(with: Data(invalid.json.utf8)) as? [String: Any])
    #expect(invalidBody["planID"] == nil)
    let malformed = try await tools.call("folio_prepare", argumentsJSON: encode(["action": "concept", "node": ref, "name": "revision 없음"]))
    #expect(malformed.isError && malformed.exitCode == 2)
    let catalogue = try #require(tools.descriptors.first { $0.name == "folio_prepare" })
    let schema = try #require(JSONSerialization.jsonObject(with: Data(catalogue.inputSchemaJSON.utf8)) as? [String: Any])
    #expect((schema["oneOf"] as? [Any])?.isEmpty == false)
    #expect(invalidBody["schemaVersion"] as? Int == 1 && invalidBody["command"] as? String == "folio_prepare")
    try await session.close()
  }

  @Test func relationCursorReturnsTheTwentyFirstAndRejectsChangedGraph() async throws {
    let f = try ToolFixture(); defer { f.remove() }
    let session = try await f.open()
    let profile = try await session.prepareKnowledgeProfile(.personal, expectedRevision: nil, operationID: UUID())
    _ = try await session.executeKnowledgeProfile(profile)
    for index in 0...21 {
      let concept = WikiKnowledgeConcept(id: "node-\(index)", labels: [.init(language: "ko", preferred: "개념 \(index)")],
        mentions: [], nodeKind: .concept, provenance: .init(origin: .userAuthored))
      _ = try await session.executeKnowledgeConcept(session.prepareKnowledgeConcept(concept, operationID: UUID()))
    }
    let center = RecordReference(kind: .concept, recordID: "node-0")
    for index in 1...21 {
      let target = RecordReference(kind: .concept, recordID: "node-\(index)")
      let assertion = WikiKnowledgeAssertion(id: "edge-\(index)", statement: .init(text: "관련", citations: [], origin: .unquoted),
        polarity: .affirmed, conceptIDs: [center.recordID, target.recordID], evidence: [],
        form: .binary(subject: center, predicateID: "urn:folio:predicate:broader", object: .node(target)), provenance: .init(origin: .userAuthored))
      let review = try await session.knowledgeGraphReview(for: assertion)
      _ = try await session.executeKnowledgeAssertion(session.prepareKnowledgeAssertion(assertion, graphReview: review, operationID: UUID()))
    }
    let tools = try session.knowledgeTools()
    let assertions = try await object(tools, "folio_find", ["kind": "assertion"])
    #expect((assertions["nodes"] as? [Any])?.count == 20)
    let assertionCursor = try #require(assertions["nextCursor"] as? String)
    let finalAssertions = try await object(tools, "folio_find", ["kind": "assertion", "cursor": assertionCursor])
    #expect((finalAssertions["nodes"] as? [Any])?.count == 1)
    let changedKind = try await tools.call("folio_find", argumentsJSON: encode(["cursor": assertionCursor]))
    #expect(changedKind.isError && changedKind.exitCode == 3)
    let malformed = try await tools.call("folio_find", argumentsJSON: encode(["cursor": Data("[]".utf8).base64EncodedString()]))
    #expect(malformed.isError && malformed.exitCode == 2)
    let ref = ["kind": "concept", "recordID": center.recordID]
    let first = try await object(tools, "folio_query", ["node": ref])
    let cursor = try #require(first["nextCursor"] as? String)
    #expect((first["directClaims"] as? [Any])?.count == 20)
    #expect(first["complete"] as? Bool == false && first["coverageComplete"] as? Bool == true)
    let last = try await object(tools, "folio_query", ["node": ref, "cursor": cursor])
    #expect((last["directClaims"] as? [Any])?.count == 1 && last["complete"] as? Bool == true)
    let currentCenter = try await session.readKnowledgeConcept(id: center.recordID)
    let changed = WikiKnowledgeConcept(id: center.recordID, labels: [.init(language: "ko", preferred: "바뀐 개념")], mentions: [],
      nodeKind: .concept, provenance: .init(origin: .userAuthored))
    _ = try await session.executeKnowledgeConcept(session.prepareKnowledgeConcept(changed, expectedRevision: currentCenter.revision, operationID: UUID()))
    let expired = try await tools.call("folio_query", argumentsJSON: encode(["node": ref, "cursor": cursor]))
    #expect(expired.isError && expired.exitCode == 3)
    try await session.close()
  }

  @Test func nameQueryKeepsMeaningsSeparateAndNeverPublishesStoredQuotations() async throws {
    let f = try ToolFixture(); defer { f.remove() }
    let quote = "인출 연습으로 기억을 되살린다."
    try Data("---\nid: note\n---\n# 학습\n\(quote)\n".utf8).write(to: f.root.appendingPathComponent("notes/note.md"))
    let session = try await f.open()
    let evidence = try #require(try await session.knowledgeAnswer("인출 연습").evidence.first)
    for id in ["study", "bank"] {
      let concept = WikiKnowledgeConcept(id: id, domain: id, labels: [.init(language: "ko", preferred: id, aliases: ["인출"])],
        mentions: [], definition: .init(text: id + " 뜻", citations: [], origin: .unquoted), provenance: .init(origin: .userAuthored))
      _ = try await session.executeKnowledgeConcept(session.prepareKnowledgeConcept(concept, operationID: UUID()))
    }
    let claim = WikiKnowledgeAssertion(id: "recall", statement: .init(text: quote,
      citations: [.init(evidenceID: evidence.id, quote: quote)]), polarity: .affirmed, conceptIDs: ["study"], evidence: [.init(evidence: evidence)])
    _ = try await session.executeKnowledgeAssertion(session.prepareKnowledgeAssertion(claim, operationID: UUID()))
    let tools = try session.knowledgeTools()
    let ambiguous = try await object(tools, "folio_query", ["name": "인출"])
    #expect((ambiguous["choices"] as? [Any])?.count == 2 && ambiguous["concept"] == nil && ambiguous["claims"] == nil)
    let selected = try await object(tools, "folio_query", ["name": "인출", "conceptID": "study"])
    #expect((selected["concept"] as? [String: Any])?["definition"] as? String == "study 뜻")
    let row = try #require((selected["claims"] as? [[String: Any]])?.first)
    #expect(row["polarity"] as? String == "affirmed" && row["evidenceIDs"] as? [String] == [evidence.id])
    #expect(row["reviewState"] as? String == "verified")
    let summary = try encode(selected)
    #expect(!summary.contains(quote))
    let outside = try await tools.call("folio_query", argumentsJSON: encode(["name": "인출", "documentID": "note"]))
    #expect(outside.isError && outside.exitCode == 2)
    try await session.close()
  }

  @Test func queryKeepsFieldsOnTheirClaimAndLinksQuotedFieldsWithoutText() async throws {
    let f = try ToolFixture(); defer { f.remove() }
    let quote = "개정판 야간 기준 37 분"
    try Data("---\nid: note\n---\n# 시간\n\(quote)\n".utf8).write(to: f.root.appendingPathComponent("notes/note.md"))
    let session = try await f.open()
    let evidence = try #require(try await session.knowledgeAnswer("야간 기준").evidence.first)
    let concept = WikiKnowledgeConcept(id: "duration", labels: [.init(language: "ko", preferred: "소요 시간")],
      mentions: [], provenance: .init(origin: .userAuthored))
    _ = try await session.executeKnowledgeConcept(session.prepareKnowledgeConcept(concept, operationID: UUID()))
    func written(_ text: String) -> WikiKnowledgeAssertionText { .init(text: text, citations: [], origin: .unquoted) }
    func cited(_ text: String) -> WikiKnowledgeAssertionText {
      .init(text: text, citations: [.init(evidenceID: evidence.id, quote: quote)])
    }
    let personal = WikiKnowledgeAssertion(id: "estimate", statement: written("내 예상"), polarity: .affirmed,
      conceptIDs: [concept.id], conditions: [written("주간")], value: written("1"), unit: written("시간"),
      edition: written("초판"), evidence: [], provenance: .init(origin: .userAuthored))
    let sourced = WikiKnowledgeAssertion(id: "reported", statement: cited(quote), polarity: .affirmed,
      conceptIDs: [concept.id], conditions: [cited("야간")], value: cited("37"), unit: cited("분"),
      edition: cited("개정판"), evidence: [.init(evidence: evidence)])
    for claim in [personal, sourced] {
      _ = try await session.executeKnowledgeAssertion(session.prepareKnowledgeAssertion(claim, operationID: UUID()))
    }
    let result = try await object(session.knowledgeTools(), "folio_query", ["name": "소요 시간", "conceptID": concept.id])
    let rows = try #require(result["claims"] as? [[String: Any]])
    #expect(rows.count == 2)
    let own = try #require(rows.first { $0["statement"] as? String == "내 예상" })
    let quoted = try #require(rows.first { $0["statementOrigin"] as? String == "quoted" })
    #expect(quoted["reviewState"] as? String == "verified")
    #expect(own["reviewState"] as? String == "unquoted")
    for (key, expected) in ["conditions": "주간", "value": "1", "unit": "시간", "edition": "초판"] {
      func field(_ row: [String: Any]) -> [String: Any]? {
        key == "conditions" ? (row[key] as? [[String: Any]])?.first : row[key] as? [String: Any]
      }
      #expect(field(own)?["text"] as? String == expected)
      let link = try #require(field(quoted))
      #expect(link["origin"] as? String == "quoted" && link["text"] == nil)
      #expect(link["evidenceIDs"] as? [String] == [evidence.id])
    }
    let summary = try encode(result)
    #expect(!summary.contains(quote))
    try await session.close()
  }

  @Test func sourceSearchHandlesRemainBoundToCurrentOriginalAfterRestart() async throws {
    let f = try ToolFixture(); defer { f.remove() }
    let original = "---\nid: original\n---\n# 회상 연습\n\n회상 연습은 배운 내용을 직접 떠올리는 개인 학습 방법이다.\n"
    let url = f.root.appendingPathComponent("notes/original.md")
    try Data(original.utf8).write(to: url)
    let session = try await f.open()
    let tools = try session.knowledgeTools()
    let answer = try await object(tools, "folio_search", ["query": "회상 연습"])
    let evidence = try #require(answer["evidence"] as? [[String: Any]])
    let handle = try #require(evidence.first?["handle"] as? String)
    #expect(evidence.contains { ($0["text"] as? String)?.contains("직접 떠올리는") == true })
    try await session.close()
    let reopened = try await f.open()
    let resumed = try reopened.knowledgeTools()
    #expect(try await object(resumed, "folio_pdf", ["action": "context", "handle": handle])["complete"] as? Bool == true)
    try Data((original + "\n내용 변경\n").utf8).write(to: url)
    let changed = try await resumed.call("folio_pdf", argumentsJSON: encode(["action": "context", "handle": handle]))
    #expect(changed.isError && changed.exitCode == 3)
    #expect(!changed.json.contains("직접 떠올리는"))
    try await reopened.close()
  }

  @Test func strictInputsPreserveModelOriginAndReceiptFirstExecution() async throws {
    let f = try ToolFixture(); defer { f.remove() }
    let session = try await f.open()
    let readOnly = try session.knowledgeTools()
    #expect(!readOnly.descriptors.contains { $0.name == "folio_execute" })
    let denied = try await readOnly.call("folio_prepare", argumentsJSON: #"{"action":"concept","name":"회상"}"#)
    #expect(denied.isError)
    let tools = try session.knowledgeTools(access: .readWrite, producerID: "test.agent")
    for input in [#"{"action":"concept","name":"회상","provenance":{"origin":"userAuthored"}}"#,
      #"{"action":"retire","node":{"kind":"concept","recordID":"fake","path":"notes/escape.md"},"expectedRevision":"fake"}"#] {
      #expect(try await tools.call("folio_prepare", argumentsJSON: input).isError)
    }
    let prepared = try await object(tools, "folio_prepare", ["action": "concept", "name": "회상 연습"])
    let id = try #require(prepared["planID"] as? String)
    let ref = try #require(prepared["node"] as? [String: String])
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("notes/" + ref["recordID"]! + ".md").path))
    let result = try await object(tools, "folio_execute", ["planID": id])
    #expect(result["status"] as? String == "committed")
    #expect(try await object(tools, "folio_execute", ["planID": id])["status"] as? String == "committed")
    let node = try await session.knowledgeGraphNode(.init(kind: .concept, recordID: ref["recordID"]!))
    #expect(node.provenance?.origin == .modelProposal && node.provenance?.providerID == "test.agent")
    #expect(node.provenance?.inputDigest?.count == 64)
    let retired = try await object(tools, "folio_prepare", ["action": "retire", "node": ref, "expectedRevision": node.revision])
    _ = try await object(tools, "folio_execute", ["planID": retired["planID"]!])
    #expect(try await session.knowledgeGraphNode(node.reference).state == "retired")
    try await session.close()
    #expect(try await tools.call("folio_find", argumentsJSON: "{}").isError)
  }

  @Test func profileCommitAndLostPreparedEditResumeWithoutDuplicatingTheObject() async throws {
    let f = try ToolFixture(); defer { f.remove() }
    let session = try await f.open()
    let tools = try session.knowledgeTools(access: .readWrite)
    var refs: [[String: String]] = []
    for name in ["내 실험", "내 방법"] {
      let plan = try await object(tools, "folio_prepare", ["action": "concept", "name": name])
      refs.append(try #require(plan["node"] as? [String: String]))
      _ = try await object(tools, "folio_execute", ["planID": plan["planID"]!])
    }
    let prepared = try await object(tools, "folio_prepare", ["action": "relation", "subject": refs[0], "object": refs[1],
      "predicate": ["label": "사용한다", "definition": "이 개인 작업에서 사용한 방법을 연결한다."]])
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("_ontology.md").path))
    let id = try #require(UUID(uuidString: prepared["planID"] as? String ?? ""))
    let data = try #require(try session.knowledgeToolCheckpoint(id, contextID: session.editingContextID))
    var checkpoint = try JSONDecoder().decode(KnowledgeToolPlan.self, from: data)
    let profileEdit = try WikiPreparedEdit(checkpoint: #require(checkpoint.profileEdit))
    checkpoint.profileSubmitted = true
    try session.storeKnowledgeToolCheckpoint(JSONEncoder().encode(checkpoint), id: id, contextID: session.editingContextID)
    _ = try await session.executeKnowledgeProfile(profileEdit)
    let profileBytes = try Data(contentsOf: f.root.appendingPathComponent("_ontology.md"))
    // The primary prepare may have written its own domain intent before a host
    // checkpoint was published. Its exact edit is unavailable, so never replay.
    checkpoint.preparingPrimary = true
    try session.storeKnowledgeToolCheckpoint(JSONEncoder().encode(checkpoint), id: id, contextID: session.editingContextID)
    try await session.close()
    let reopened = try await f.open()
    let resumed = try reopened.knowledgeTools(access: .readWrite)
    let observed = try await object(resumed, "folio_operation", ["planID": id.uuidString])
    #expect(observed["status"] as? String == "needsPreparation")
    #expect(try await object(resumed, "folio_execute", ["planID": id.uuidString])["status"] as? String == "needsPreparation")
    let fresh = try await object(resumed, "folio_prepare", ["retryPlanID": id.uuidString])
    #expect(fresh["node"] as? [String: String] == prepared["node"] as? [String: String])
    #expect(fresh["planID"] as? String != id.uuidString.lowercased())
    #expect(try await object(resumed, "folio_execute", ["planID": fresh["planID"]!])["status"] as? String == "committed")
    #expect(try Data(contentsOf: f.root.appendingPathComponent("_ontology.md")) == profileBytes)
    let links = try await object(resumed, "folio_query", ["node": refs[0]])
    #expect((links["directClaims"] as? [Any])?.count == 1)
    // Also recover the earlier boundary: checkpoint says submitted, but the
    // profile writer never started and both source revisions are unchanged.
    let beforeWrite = try await object(resumed, "folio_prepare", ["action": "relation", "subject": refs[0], "object": refs[1],
      "predicate": ["label": "참고한다", "definition": "이 작업에서 참고하는 대상을 연결한다."]])
    let beforeID = try #require(UUID(uuidString: beforeWrite["planID"] as? String ?? ""))
    let beforeData = try #require(try reopened.knowledgeToolCheckpoint(beforeID, contextID: reopened.editingContextID))
    var unsubmitted = try JSONDecoder().decode(KnowledgeToolPlan.self, from: beforeData)
    unsubmitted.profileSubmitted = true
    try reopened.storeKnowledgeToolCheckpoint(JSONEncoder().encode(unsubmitted), id: beforeID, contextID: reopened.editingContextID)
    #expect(try await object(resumed, "folio_operation", ["planID": beforeID.uuidString])["status"] as? String == "needsPreparation")
    let recovered = try await object(resumed, "folio_prepare", ["retryPlanID": beforeID.uuidString])
    #expect(recovered["node"] as? [String: String] == beforeWrite["node"] as? [String: String])
    #expect(try await object(resumed, "folio_execute", ["planID": recovered["planID"]!])["status"] as? String == "committed")
    try await reopened.close()
  }

  @Test func conflictingSourceAndUnsavedHumanDraftAreNeverOverwritten() async throws {
    let f = try ToolFixture(); defer { f.remove() }
    let session = try await f.open()
    let tools = try session.knowledgeTools(access: .readWrite)
    let prepared = try await object(tools, "folio_prepare", ["action": "concept", "name": "내 개념"])
    _ = try await object(tools, "folio_execute", ["planID": prepared["planID"]!])
    let ref = try #require(prepared["node"] as? [String: String])
    let node = try await session.knowledgeGraphNode(.init(kind: .concept, recordID: ref["recordID"]!))
    let args: [String: Any] = ["action": "concept", "node": ref, "expectedRevision": node.revision, "name": "바꾸려던 이름"]
    let planned = try await object(tools, "folio_prepare", args)
    let url = f.root.appendingPathComponent("notes/" + ref["recordID"]! + ".md")
    var current = try Data(contentsOf: url); current.append(contentsOf: "\n사용자가 추가한 메모\n".utf8)
    try current.write(to: url)
    _ = try await object(tools, "folio_execute", ["planID": planned["planID"]!])
    #expect(try Data(contentsOf: url) == current)
    let stale = try await tools.call("folio_prepare", argumentsJSON: encode(args))
    #expect(stale.isError)
    try await session.openWorkspace(at: f.root)
    try await session.openDocument(id: ref["recordID"]!)
    try session.updateDraft(session.draftText + "\n저장하지 않은 내 초안\n")
    let updated = try await session.knowledgeGraphNode(node.reference)
    let conflict = try await tools.call("folio_prepare", argumentsJSON: encode(["action": "retire", "node": ref, "expectedRevision": updated.revision]))
    #expect(conflict.isError && session.draftText.contains("저장하지 않은 내 초안"))
    #expect(try Data(contentsOf: url) == current)
    try await session.close()
  }

  private func object(_ tools: FolioKnowledgeTools, _ name: String, _ arguments: [String: Any]) async throws -> [String: Any] {
    let value = try await tools.call(name, argumentsJSON: encode(arguments))
    #expect(!value.isError, Comment(rawValue: value.json))
    return try #require(try JSONSerialization.jsonObject(with: Data(value.json.utf8)) as? [String: Any])
  }
  private func encode(_ arguments: [String: Any]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]), as: UTF8.self)
  }
}

@MainActor private struct ToolFixture {
  let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolioTools-" + UUID().uuidString)
  var root: URL { base.appendingPathComponent("Source") }
  init() throws {
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    try FolioSession.createWorkspace(at: root, name: "개인 온톨로지")
  }
  @MainActor func open() async throws -> FolioSession {
    let session = FolioSession(configuration: try .init(stateDirectory: base.appendingPathComponent("State"), namespace: "folio.tool.tests"))
    try await session.openWorkspace(at: root)
    return session
  }
  func remove() { try? FileManager.default.removeItem(at: base) }
}

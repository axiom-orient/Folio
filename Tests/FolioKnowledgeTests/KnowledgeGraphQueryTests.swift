import FolioOntology
import Foundation
import Testing
@testable import FolioKnowledge
@testable import FolioKnowledgeApple

@Suite struct KnowledgeGraphQueryTests {
  @Test func personalMetadataRemainsVisibleWithoutBecomingSourceEvidence() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    try fixture.write("---\nid: source\n---\n# Original\nA primary-source sentence.\n", path: "notes/source.md")
    try await savePersonal("alpha", name: "내 분류", kind: .class, in: fixture)
    let inventory = try await fixture.workspace.knowledgeGraphInventory()
    #expect(inventory.concepts.map { $0.concept.id } == ["alpha"])
    #expect(inventory.recordCurrentness["alpha"] == .notApplicable)
    #expect(!inventory.atomicSnapshot)
    #expect(try await fixture.workspace.knowledgeGraphInventory(includePersonal: false).concepts.isEmpty)
    #expect(try await fixture.workspace.knowledgeGraphInventory(documentID: "source").concepts.isEmpty)
    let sourceOnly = try await WikiKnowledgeQuery(workspace: fixture.workspace).answer("내 분류")
    #expect(sourceOnly.evidence.isEmpty)
    let node = try await fixture.workspace.knowledgeGraphNode(.init(kind: .concept, recordID: "alpha"))
    #expect(node.nodeKind == .class)
    if case .concept(let record) = node.record { #expect(record.concept.id == "alpha") }
    else { Issue.record("A Concept ID must not return an Assertion record.") }
    let neighborhood = try await fixture.workspace.knowledgeGraphRelations(node: node.reference)
    #expect(neighborhood.complete && neighborhood.inventory.concepts.count == 1)
    #expect(neighborhood.result.relations.isEmpty && neighborhood.inventory.profileIdentity == nil)
    await fixture.workspace.close()
  }

  @Test func personalContextSeparatesMeaningsStatementsAndInferences() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let workspace = fixture.workspace
    let profile = try await workspace.prepareKnowledgeProfile(.personal, expectedRevision: nil, operationID: UUID())
    _ = try await workspace.executeKnowledgeProfile(profile)
    for id in ["practice", "learning", "activity"] { try await savePersonal(id, name: id, kind: .class, in: fixture) }
    let thought = WikiKnowledgeAssertion(id: "thought", statement: .init(text: "매일 복습한다", citations: [], origin: .unquoted),
      conceptIDs: ["practice"], evidence: [], provenance: .init(origin: .userAuthored))
    let plan = try await workspace.prepareKnowledgeAssertion(thought, operationID: UUID())
    _ = try await workspace.executeKnowledgeAssertion(plan)
    for (subject, object) in [("practice", "learning"), ("learning", "activity")] {
      let relation = WikiKnowledgeAssertion(id: subject + "-parent", statement: thought.statement,
        polarity: .affirmed, conceptIDs: [subject, object], evidence: [],
        form: .binary(subject: .init(kind: .concept, recordID: subject), predicateID: "urn:folio:predicate:subclassOf",
          object: .node(.init(kind: .concept, recordID: object))), provenance: .init(origin: .userAuthored))
      let review = try await workspace.knowledgeGraphReview(for: relation)
      let plan = try await workspace.prepareKnowledgeAssertion(relation, graphReview: review, operationID: UUID())
      _ = try await workspace.executeKnowledgeAssertion(plan)
    }
    try await savePersonal("other", name: "Practice", in: fixture)
    let ambiguous = try await workspace.knowledgeContext("practice")
    #expect(ambiguous.choices.count == 2 && ambiguous.concept == nil && ambiguous.claims.isEmpty)
    let context = try await workspace.knowledgeContext("PRACTICE", conceptID: "practice")
    #expect(context.complete && context.claims == [thought])
    #expect(context.relations.map(\.id) == ["practice-parent"])
    #expect(context.inferences.first?.object.id == "activity")
    #expect(context.inferences.first?.premises.map(\.id) == ["practice-parent", "learning-parent"])
    let category = try await workspace.knowledgeContext("activity")
    #expect(category.classification.map(\.subject.id) == ["learning", "practice"])
    #expect(category.classification.last?.premises == context.inferences.first?.premises)
    let original = try #require(context.relations.first)
    for conditioned in [true, false] {
      let denial = WikiKnowledgeAssertion(id: conditioned ? "sometimes" : "never", statement: original.statement,
        polarity: .negated, conceptIDs: original.conceptIDs, conditions: conditioned ? [thought.statement] : [],
        evidence: [], form: original.form, provenance: .init(origin: .userAuthored))
      let review = try await workspace.knowledgeGraphReview(for: denial)
      let plan = try await workspace.prepareKnowledgeAssertion(denial, graphReview: review, operationID: UUID())
      _ = try await workspace.executeKnowledgeAssertion(plan)
      let disputed = try await workspace.knowledgeContext("practice", conceptID: "practice")
      if conditioned {
        #expect(disputed.conflicts.isEmpty && !disputed.inferences.isEmpty)
      } else {
        #expect(disputed.conflicts.first?.negated == [denial] && disputed.conflicts.first?.affirmed == [original])
        #expect(disputed.inferences.isEmpty && disputed.relations.count == 3)
        #expect(try await workspace.knowledgeContext("activity").classification.map(\.subject.id) == ["learning"])
      }
    }
    await workspace.close()
  }

  @Test func pageCursorKeepsFiltersAndExpiresAfterCanonicalChange() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    for id in ["alpha", "beta", "gamma"] { try await savePersonal(id, name: "개념 \(id)", in: fixture) }
    let first = try await fixture.workspace.knowledgeGraphNodes(limit: 1)
    #expect(first.nodes.map(\.reference.recordID) == ["alpha"])
    let cursor = try #require(first.nextCursor)
    let second = try await fixture.workspace.knowledgeGraphNodes(cursor: cursor, limit: 1)
    #expect(second.nodes.map(\.reference.recordID) == ["beta"])
    await #expect(throws: WikiError.changedSource) {
      try await fixture.workspace.knowledgeGraphNodes(query: "beta", cursor: cursor, limit: 1)
    }
    await #expect(throws: WikiError.changedSource) {
      try await fixture.workspace.knowledgeGraphNodes(includePersonal: false, cursor: cursor, limit: 1)
    }
    try await savePersonal("delta", name: "추가한 개념", in: fixture)
    await #expect(throws: WikiError.changedSource) {
      try await fixture.workspace.knowledgeGraphNodes(cursor: cursor, limit: 1)
    }
    await fixture.workspace.close()
  }

  // Several full reads of 2,001 fixture files verify pagination, not a one-minute
  // filesystem throughput target. Keep a bounded deadline on smaller hosts.
  @Test(.timeLimit(.minutes(2))) func aScanBudgetResumesPastOrdinaryDocumentsInsteadOfRepeatingThePrefix() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    try await savePersonal("zz-last", name: "마지막 개인 개념", in: fixture)
    #expect(try await fixture.workspace.knowledgeGraphInventory().complete)
    let fullManifest = try await fixture.workspace.projection.ontologyGraphManifestRevision()
    for index in 0..<2_001 {
      let id = String(format: "a-%04d", index)
      try fixture.write("---\nid: \(id)\n---\n# Ordinary source\n", path: "notes/\(id).md")
    }
    let partial = try await fixture.workspace.knowledgeGraphInventory()
    #expect(!partial.complete && partial.concepts.isEmpty)
    #expect(try await fixture.workspace.projection.ontologyGraphManifestRevision() == fullManifest)
    let first = try await fixture.workspace.knowledgeGraphNodes(recordKinds: [.concept], limit: 1)
    #expect(first.nodes.isEmpty && !first.complete)
    let cursor = try #require(first.nextCursor)
    let next = try await fixture.workspace.knowledgeGraphNodes(recordKinds: [.concept], cursor: cursor, limit: 1)
    #expect(next.nodes.map(\.reference.recordID) == ["zz-last"])
    let exact = try await fixture.workspace.knowledgeGraphNode(.init(kind: .concept, recordID: "zz-last"))
    #expect(exact.title == "마지막 개인 개념")
    let exported = try await fixture.workspace.exportKnowledgeGraphJSONLD()
    #expect(exported.complete)
    #expect(String(decoding: exported.data, as: UTF8.self).contains("zz-last"))
    await fixture.workspace.close()
  }

  @Test(.timeLimit(.minutes(1)), arguments: [false, true])
  func selectedRelationsIgnoreUnrelatedDocumentsOnAColdRead(knowledgeNodes: Bool) async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let profile = try await fixture.workspace.prepareKnowledgeProfile(.personal, expectedRevision: nil, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeProfile(profile)
    for id in ["zz-last", "zz-middle", "zz-top"] { try await savePersonal(id, name: id, kind: .class, in: fixture) }
    for (id, subject, object) in [("zz-edge-1", "zz-last", "zz-middle"), ("zz-edge-2", "zz-middle", "zz-top")] {
      let assertion = WikiKnowledgeAssertion(id: id, statement: .init(text: "상위 분류", citations: [], origin: .unquoted),
        polarity: .affirmed, conceptIDs: [subject, object], evidence: [],
        form: .binary(subject: .init(kind: .concept, recordID: subject), predicateID: "urn:folio:predicate:subclassOf",
          object: .node(.init(kind: .concept, recordID: object))), provenance: .init(origin: .userAuthored))
      let review = try await fixture.workspace.knowledgeGraphReview(for: assertion)
      let plan = try await fixture.workspace.prepareKnowledgeAssertion(assertion, graphReview: review, operationID: UUID())
      _ = try await fixture.workspace.executeKnowledgeAssertion(plan)
    }
    let saved = try await fixture.workspace.readKnowledgeAssertion(id: "zz-edge-1")
    var nullableFields = saved.record.fields; nullableFields["revises"] = .null
    let nullable = try WikiOntologyRecord.replacingRecord(in: Data(contentsOf: fixture.root.appendingPathComponent(saved.relativePath)),
      with: WikiOntologyRecord(fields: nullableFields))
    try fixture.write(String(decoding: nullable, as: UTF8.self), path: saved.relativePath)
    for index in 0..<2_001 {
      let id = String(format: "a-%04d", index)
      if knowledgeNodes {
        // Valid V1 drafts have no external source dependencies.
        let record = try WikiOntologyRecord(fields: ["schemaVersion": .number("1"), "role": .string("concept"),
          "recordID": .string(id), "domain": .string(""), "state": .string("draft"), "mentions": .array([]),
          "labels": .array([.object(["language": .string("und"), "preferred": .string(id), "aliases": .array([])])])])
        try fixture.write("---\nid: \(id)\nfolio_knowledge_note: true\n" + record.frontmatterLine() + "---\n# Unrelated draft\n", path: "notes/\(id).md")
      } else { try fixture.write("---\nid: \(id)\n---\n# Ordinary source\n", path: "notes/\(id).md") }
    }
    let cold = try WikiWorkspace(root: fixture.root, localStateDirectory: fixture.base.appendingPathComponent("ColdState"))
    let start = RecordReference(kind: .concept, recordID: "zz-last")
    let end = RecordReference(kind: .concept, recordID: "zz-top")
    let coldNeighborhood = try await cold.knowledgeGraphNeighborhood(node: start, depth: 2)
    #expect(coldNeighborhood.complete)
    #expect(coldNeighborhood.inventory.concepts.count == 3 && coldNeighborhood.inventory.assertions.count == 2)
    #expect(coldNeighborhood.result.relations.contains { !$0.direct && $0.object == end })
    #expect(try await cold.knowledgeGraphPaths(from: start, to: end).result.paths.count == 1)
    await cold.close()
    await fixture.workspace.close()
  }

  @Test func changedOriginalKeepsTheRecordAndOmitsUnverifiedExportQuotations() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    try fixture.write("---\nid: source\n---\n# Original\nThe source-specific quantity is 42.\n", path: "notes/source.md")
    let answer = try await WikiKnowledgeQuery(workspace: fixture.workspace).answer("quantity", documentID: "source")
    let evidence = try #require(answer.evidence.first)
    let concept = WikiKnowledgeConcept(id: "quantity", labels: [.init(language: "en", preferred: "Quantity")],
      mentions: [.init(evidence: evidence)])
    let plan = try await fixture.workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeConcept(plan)
    try fixture.write("---\nid: source\n---\n# Original\nThe revised quantity is 43.\n", path: "notes/source.md")
    let inventory = try await fixture.workspace.knowledgeGraphInventory()
    #expect(inventory.concepts.contains { $0.concept.id == "quantity" })
    #expect(inventory.recordCurrentness["quantity"] == .unknown)
    let exported = try await fixture.workspace.exportKnowledgeGraphJSONLD()
    #expect(exported.omittedEvidenceIDs.contains(evidence.id))
    #expect(!exported.complete)
    let text = String(decoding: exported.data, as: UTF8.self)
    #expect(text.contains("UnavailableEvidence"))
    #expect(!text.contains(evidence.text))
    #expect(!text.contains(fixture.root.path))
    #expect(!text.contains("sourceScope") && !text.contains("scopeID"))
    #expect(!text.contains("TextPositionSelector"))
    await fixture.workspace.close()
  }

  @Test func graphComponentIndexesPersonalLabelsAndRetainsSourceScope() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FolioGraphComponent-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("knowledge.sqlite")
    let projection = try WikiProjection(databaseURL: url)
    let raw = try ProjectionDatabase(url: url)
    #expect(try raw.rows("SELECT value FROM metadata WHERE key='ontology_schema'").first?.first == "2")
    let metadata = try WikiOntologyRecord(fields: ["schemaVersion": .number("2"), "role": .string("concept"),
      "recordID": .string("personal"), "nodeKind": .string("class"), "state": .string("accepted")])
    try await projection.replaceOntologyRecords([.init(id: "personal", revision: "revision",
      payload: String(decoding: try metadata.encoded(), as: UTF8.self),
      labels: [.init(language: "ko", preferred: "개인 분류", aliases: ["나만의 분류"])], mentions: [])],
      manifestRevision: "graph-manifest", graph: .init(edges: [], dependencies: [], profileIdentity: "profile", complete: true))
    #expect(try await projection.ontologyGraphRecordIDs(query: "나만의", nodeKinds: ["class"]).ids == ["personal"])
    #expect(try await projection.ontologyGraphManifestRevision() == "graph-manifest")
    #expect(try await projection.ontologyConceptMatches(query: "개인 분류", sourceIDs: ["unrelated"]).matches.isEmpty)
    #expect(try raw.rows("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN ('ontology_edges','ontology_dependencies')").first?.first == "2")
  }

  @Test func sourceZIPRoundTripPreservesV2RecordsAndTheOntologyWithoutASecondStore() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let profilePlan = try await fixture.workspace.prepareKnowledgeProfile(.personal, expectedRevision: nil, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeProfile(profilePlan)
    try await savePersonal("alpha", name: "앞 개념", in: fixture)
    try await savePersonal("beta", name: "뒤 개념", in: fixture)
    let relation = WikiKnowledgeAssertion(id: "conditional-link",
      statement: .init(text: "복습할 때 두 개념을 함께 읽는다.", citations: [], origin: .unquoted),
      polarity: .affirmed, conceptIDs: ["alpha", "beta"],
      conditions: [.init(text: "복습 기간에만 적용한다.", citations: [], origin: .unquoted)],
      edition: .init(text: "개인 기록 첫 판", citations: [], origin: .unquoted), evidence: [],
      form: .binary(subject: .init(kind: .concept, recordID: "alpha"), predicateID: "urn:folio:predicate:related",
        object: .node(.init(kind: .concept, recordID: "beta"))), provenance: .init(origin: .userAuthored))
    let review = try await fixture.workspace.knowledgeGraphReview(for: relation)
    let relationPlan = try await fixture.workspace.prepareKnowledgeAssertion(relation, graphReview: review, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeAssertion(relationPlan)
    let before = try await fixture.workspace.knowledgeGraphInventory()
    let archive = try await fixture.workspace.exportSourceArchive()
    defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }
    let restoredRoot = fixture.base.appendingPathComponent("Restored")
    try WikiWorkspaceAccess.unpackSourceArchive(at: archive, to: restoredRoot)
    let originalSnapshot = try await fixture.workspace.refresh()
    for document in originalSnapshot.documents {
      #expect(try Data(contentsOf: fixture.root.appendingPathComponent(document.relativePath))
        == Data(contentsOf: restoredRoot.appendingPathComponent(document.relativePath)))
    }
    #expect(try Data(contentsOf: fixture.root.appendingPathComponent("_ontology.md"))
      == Data(contentsOf: restoredRoot.appendingPathComponent("_ontology.md")))
    #expect(!FileManager.default.fileExists(atPath: restoredRoot.appendingPathComponent("knowledge.sqlite").path))
    let restored = try WikiWorkspace(root: restoredRoot, localStateDirectory: fixture.base.appendingPathComponent("RestoredState"))
    #expect(restored.workspaceID == fixture.workspace.workspaceID)
    let after = try await restored.knowledgeGraphInventory()
    #expect(after.concepts.map { $0.concept.id } == before.concepts.map { $0.concept.id })
    #expect(after.schemaRevision == before.schemaRevision)
    let decoded = try #require(after.assertions.first { $0.assertion.id == relation.id })
    #expect(decoded.assertion == relation)
    #expect(decoded.record.schemaVersion == 2 && decoded.assertion.provenance?.origin == .userAuthored)
    #expect(after.bindingCurrentness[relation.id] == true)
    let exported = try await restored.exportKnowledgeGraphJSONLD()
    let document = try #require(try JSONSerialization.jsonObject(with: exported.data) as? [String: Any])
    #expect(document["@context"] is [String: Any])
    let graph = try #require(document["@graph"] as? [[String: Any]])
    let claim = try #require(graph.first { $0["recordID"] as? String == relation.id })
    #expect(graph.first { $0["recordID"] as? String == "alpha" }?["@id"] as? String
      == "urn:folio:workspace:" + fixture.workspace.workspaceID.uuidString.lowercased() + ":knowledge:concept:alpha")
    #expect(claim["@type"] as? String == "Claim")
    let conditions = try #require(claim["conditions"] as? [[String: Any]])
    #expect(conditions.first?["text"] as? String == relation.conditions[0].text)
    await restored.close()
    await fixture.workspace.close()
  }

  private func savePersonal(_ id: String, name: String, kind: ConceptKind = .concept,
    in fixture: KnowledgeFixture
  ) async throws {
    let value = WikiKnowledgeConcept(id: id, labels: [.init(language: "ko", preferred: name)], mentions: [],
      nodeKind: kind, provenance: .init(origin: .userAuthored))
    let plan = try await fixture.workspace.prepareKnowledgeConcept(value, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeConcept(plan)
  }
}

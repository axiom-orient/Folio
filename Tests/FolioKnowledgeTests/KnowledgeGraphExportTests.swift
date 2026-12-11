import Foundation
import Testing
@testable import FolioKnowledge
@testable import FolioKnowledgeApple

@Suite struct KnowledgeGraphExportTests {
  @Test func workspaceNamespacesSeparateResourcesAndKeepEveryInternalReferenceStable() async throws {
    let first = try KnowledgeFixture(), second = try KnowledgeFixture()
    defer { first.remove(); second.remove() }
    try await populate(first, predicateMeaning: "내가 두 대상을 함께 사용한다.")
    try await populate(second, predicateMeaning: "내가 두 대상을 순서대로 사용한다.")

    let firstExport = try await first.workspace.exportKnowledgeGraphJSONLD(includeDerived: true)
    #expect(firstExport.complete)
    let json = String(decoding: firstExport.data, as: UTF8.self)
    #expect(json.range(of: #""@version"\s*:\s*1\.1(?=\s*[,}])"#, options: .regularExpression) != nil)
    #expect(json.contains("1.1000000000000001"))
    if let output = ProcessInfo.processInfo.environment["FOLIO_JSONLD_TEST_OUTPUT"] {
      try firstExport.data.write(to: URL(fileURLWithPath: output), options: .atomic)
    }
    let firstGraph = try graph(firstExport)
    let firstIDs = try resourceIDs(firstGraph)
    let repeated = try await first.workspace.exportKnowledgeGraphJSONLD(includeDerived: true)
    #expect(try resourceIDs(graph(repeated)) == firstIDs)
    let secondExport = try await second.workspace.exportKnowledgeGraphJSONLD(includeDerived: true)
    #expect(secondExport.complete)
    let secondGraph = try graph(secondExport)
    #expect(try firstIDs.isDisjoint(with: resourceIDs(secondGraph)))

    for (fixture, resources) in [(first, firstGraph), (second, secondGraph)] {
      let namespace = "urn:folio:workspace:" + fixture.workspace.workspaceID.uuidString.lowercased() + ":"
      let ids = try resourceIDs(resources)
      #expect(ids.allSatisfy { $0.hasPrefix(namespace) })
      #expect(ids.contains(namespace + "knowledge:concept:a"))
      #expect(resources.contains { $0["@type"] as? String == "SourceEvidence" })
      #expect(resources.contains { $0["@type"] as? String == "DerivedRelation" })
      #expect(resources.contains { $0["@type"] as? String == "ExportManifest" })
      for resource in resources { #expect(internalReferences(resource).isSubset(of: ids)) }

      let custom = try #require(resources.first {
        $0["@type"] as? String == "PredicateDefinition" && $0["predicateID"] as? String == "urn:mine:uses"
      })
      let claim = try #require(resources.first { $0["recordID"] as? String == "custom" })
      #expect((claim["predicate"] as? [String: String])?["@id"] == custom["@id"] as? String)
      #expect(claim["predicateID"] as? String == "urn:mine:uses")
      #expect(resources.contains {
        ($0["correspondingPredicate"] as? [String: String])?["@id"] == "http://www.w3.org/2004/02/skos/core#broader"
      })
      let revision = try #require(resources.first { $0["recordID"] as? String == "note-new" })
      #expect((revision["revises"] as? [String: String])?["@id"] == namespace + "knowledge:assertion:note-old")
      let bytes = String(decoding: try JSONSerialization.data(withJSONObject: resources, options: [.withoutEscapingSlashes]), as: UTF8.self)
      #expect(!bytes.contains(fixture.root.path))
      #expect(!bytes.contains("sourceScope") && !bytes.contains("scopeID"))
    }
    await first.workspace.close()
    await second.workspace.close()
  }

  private func populate(_ fixture: KnowledgeFixture, predicateMeaning: String) async throws {
    try fixture.write("---\nid: source\n---\n# Original\nThe shared source sentence is preserved.\n", path: "notes/source.md")
    let answer = try await WikiKnowledgeQuery(workspace: fixture.workspace).answer("shared")
    let evidence = try #require(answer.evidence.first)
    let definition = WikiKnowledgePredicateDefinition(id: "urn:mine:uses", label: "사용한다", definition: predicateMeaning,
      subjectKinds: [.concept], objectKinds: [.concept])
    let profile = WikiKnowledgeProfile(predicates: WikiKnowledgeProfile.personal.predicates + [definition])
    let profilePlan = try await fixture.workspace.prepareKnowledgeProfile(profile, expectedRevision: nil, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeProfile(profilePlan)
    for id in ["a", "b", "c"] {
      let concept = WikiKnowledgeConcept(id: id, labels: [.init(language: "ko", preferred: "개념 " + id)],
        mentions: id == "a" ? [.init(evidence: evidence)] : [], nodeKind: .concept,
        definition: id == "a" ? .init(text: evidence.text,
          citations: [.init(evidenceID: evidence.id, quote: evidence.text)]) : nil,
        provenance: .init(origin: .userAuthored))
      let plan = try await fixture.workspace.prepareKnowledgeConcept(concept, operationID: UUID())
      _ = try await fixture.workspace.executeKnowledgeConcept(plan)
    }
    for (id, subject, object, predicate) in [
      ("ab", "a", "b", "urn:folio:predicate:broader"),
      ("bc", "b", "c", "urn:folio:predicate:broader"),
      ("custom", "a", "c", "urn:mine:uses")
    ] {
      let relation = WikiKnowledgeAssertion(id: id, statement: .init(text: "내 관계", citations: [], origin: .unquoted),
        polarity: .affirmed, conceptIDs: [subject, object], evidence: [],
        form: .binary(subject: .init(kind: .concept, recordID: subject), predicateID: predicate,
          object: .node(.init(kind: .concept, recordID: object))), provenance: .init(origin: .userAuthored))
      try await save(relation, in: fixture)
    }
    for id in ["note-old", "note-new"] {
      let thought = WikiKnowledgeAssertion(id: id, statement: .init(text: "내 기록 1.1000000000000001", citations: [], origin: .unquoted),
        conceptIDs: ["a"], evidence: [], form: .text, provenance: .init(origin: .userAuthored),
        revises: id == "note-new" ? .init(kind: .assertion, recordID: "note-old") : nil)
      try await save(thought, in: fixture)
    }
  }

  private func save(_ assertion: WikiKnowledgeAssertion, in fixture: KnowledgeFixture) async throws {
    let review = try await fixture.workspace.knowledgeGraphReview(for: assertion)
    let plan = try await fixture.workspace.prepareKnowledgeAssertion(assertion, graphReview: review, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeAssertion(plan)
  }

  private func graph(_ exported: WikiKnowledgeGraphExport) throws -> [[String: Any]] {
    let object = try #require(JSONSerialization.jsonObject(with: exported.data) as? [String: Any])
    return try #require(object["@graph"] as? [[String: Any]])
  }

  private func resourceIDs(_ resources: [[String: Any]]) throws -> Set<String> {
    try Set(resources.map { try #require($0["@id"] as? String) })
  }

  private func internalReferences(_ value: Any) -> Set<String> {
    if let object = value as? [String: Any] {
      var result = Set<String>()
      if let id = object["@id"] as? String { result.insert(id) }
      for (key, nested) in object where key != "correspondingPredicate" {
        result.formUnion(internalReferences(nested))
      }
      return result
    }
    if let array = value as? [Any] { return array.reduce(into: Set<String>()) { $0.formUnion(internalReferences($1)) } }
    return []
  }
}

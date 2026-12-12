import Foundation
import Testing
import FolioKnowledge
@testable import FolioKnowledgeApple

@Suite struct KnowledgeAssertionComparisonTests {
  @Test func comparisonPreservesOriginalFacetsAndNeverWritesSourceOrOperationState() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    let stored = try await populate(f)
    let before = try preservedFiles(f)
    let comparison = try await f.workspace.compareKnowledgeAssertions(conceptID: "thermal")
    #expect(comparison.conceptID == "thermal" && comparison.documentID == nil)
    #expect(comparison.complete && comparison.diagnostics.isEmpty && !comparison.atomicSnapshot)
    #expect(comparison.records.map(\.assertion) == ["a", "b", "c"].compactMap { stored[$0]?.assertion })
    #expect(comparison.differingFacets == Set(WikiKnowledgeAssertionComparison.Facet.allCases))
    #expect(comparison.missingFacets == [.polarity, .conditions, .value, .unit, .edition])
    let first = try #require(comparison.records.first?.assertion)
    let second = try #require(comparison.records.dropFirst().first?.assertion)
    #expect(first.value?.text == "42" && first.unit?.text == "W/(m K)" && first.edition?.text == "Edition 2")
    #expect(second.value?.text == "39" && second.unit?.text == "mW/(m K)" && second.edition?.text == "Edition 3")
    #expect(first.conditions.map(\.text) == ["20 °C"] && second.conditions.map(\.text) == ["25 °C"])
    #expect(try preservedFiles(f) == before)
    await f.workspace.close()
  }

  @Test func comparisonRetainsSelectedSourceAndReportsItsEnumerationLimit() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    _ = try await populate(f)
    let limited = try await f.workspace.compareKnowledgeAssertions(conceptID: "thermal", limit: 1)
    #expect(limited.records.map(\.assertion.id) == ["a"])
    #expect(!limited.complete && !limited.diagnostics.isEmpty)
    #expect(limited.differingFacets.isEmpty && limited.missingFacets.isEmpty)

    let selected = try await f.workspace.compareKnowledgeAssertions(conceptID: "thermal", documentID: "book-b")
    #expect(selected.documentID == "book-b" && selected.complete)
    #expect(selected.records.map(\.assertion.id) == ["b"])
    #expect(selected.records.flatMap { $0.assertion.allEvidence }.allSatisfy { $0.source.documentID == "book-b" })
    #expect(selected.differingFacets.isEmpty)
    let absent = try await f.workspace.compareKnowledgeAssertions(conceptID: "thermal", documentID: "book-a", query: "not")
    #expect(absent.complete && absent.records.isEmpty && absent.differingFacets.isEmpty && absent.missingFacets.isEmpty)
    await #expect(throws: WikiError.self) {
      try await f.workspace.compareKnowledgeAssertions(conceptID: "thermal", documentID: "missing")
    }
    await f.workspace.close()
  }

  @Test func staleOriginalOrConceptIsNeverPresentedAsACompleteCurrentComparison() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    _ = try await populate(f)
    try f.write(sourceB + "\nChanged original.\n", path: "notes/book-b.md")
    let partial = try await f.workspace.compareKnowledgeAssertions(conceptID: "thermal")
    #expect(partial.records.map(\.assertion.id) == ["a", "c"])
    #expect(!partial.complete && !partial.diagnostics.isEmpty)
    try f.write(sourceB, path: "notes/book-b.md")

    let previous = try await f.workspace.readKnowledgeConcept(id: "thermal")
    let changed = WikiKnowledgeConcept(id: previous.concept.id, domain: "physics",
      labels: [.init(language: "en", preferred: "coefficient", aliases: ["thermal coefficient"])],
      mentions: previous.concept.mentions)
    let update = try await f.workspace.prepareKnowledgeConcept(changed, relativePath: previous.relativePath,
      expectedRevision: previous.revision, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeConcept(update)
    let before = try preservedFiles(f)
    let staleBindings = try await f.workspace.compareKnowledgeAssertions(conceptID: "thermal")
    #expect(staleBindings.records.isEmpty && !staleBindings.complete && !staleBindings.diagnostics.isEmpty)
    #expect(staleBindings.differingFacets.isEmpty && staleBindings.missingFacets.isEmpty)
    #expect(try preservedFiles(f) == before)

    try f.write(sourceA + "\nChanged concept original.\n", path: "notes/book-a.md")
    await #expect(throws: WikiError.changedSource) {
      try await f.workspace.compareKnowledgeAssertions(conceptID: "thermal")
    }
    await f.workspace.close()
  }

  private var sourceA: String {
    "---\nid: book-a\n---\n# Measurement\nThe coefficient is 42 W/(m K) at 20 °C.\nEdition 2\n"
  }
  private var sourceB: String {
    "---\nid: book-b\n---\n# Measurement\nThe coefficient is not 39 mW/(m K) at 25 °C.\nEdition 3\n"
  }

  private func populate(_ f: KnowledgeFixture) async throws -> [String: WikiKnowledgeAssertionRecord] {
    try f.write(sourceA, path: "notes/book-a.md")
    try f.write(sourceB, path: "notes/book-b.md")
    let sources = try await f.workspace.knowledgeInventory().sources
    let a = try #require(sources.first { $0.documentID == "book-a" })
    let b = try #require(sources.first { $0.documentID == "book-b" })
    let qa = try #require(try await f.workspace.knowledgeBlocks(for: a).evidence.first)
    let qb = try #require(try await f.workspace.knowledgeBlocks(for: b).evidence.first)
    let concept = WikiKnowledgeConcept(id: "thermal", labels: [.init(language: "en", preferred: "coefficient")],
      mentions: [.init(evidence: qa)])
    let conceptPlan = try await f.workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeConcept(conceptPlan)
    func field(_ text: String, _ evidence: WikiKnowledgeEvidence) -> WikiKnowledgeAssertionText {
      .init(text: text, citations: [.init(evidenceID: evidence.id, quote: text)])
    }
    let claims: [WikiKnowledgeAssertion] = [
      .init(id: "a", statement: field("The coefficient is 42 W/(m K) at 20 °C.", qa), polarity: .affirmed,
        conceptIDs: [concept.id], conditions: [field("20 °C", qa)], value: field("42", qa),
        unit: field("W/(m K)", qa), edition: field("Edition 2", qa), evidence: [.init(evidence: qa)]),
      .init(id: "b", statement: field("The coefficient is not 39 mW/(m K) at 25 °C.", qb), polarity: .negated,
        conceptIDs: [concept.id], conditions: [field("25 °C", qb)], value: field("39", qb),
        unit: field("mW/(m K)", qb), edition: field("Edition 3", qb), evidence: [.init(evidence: qb)]),
      .init(id: "c", statement: field("The coefficient is 42 W/(m K) at 20 °C.", qa),
        conceptIDs: [concept.id], evidence: [.init(evidence: qa)]),
      .init(id: "unrelated", statement: field("The coefficient is 42 W/(m K) at 20 °C.", qa), evidence: [.init(evidence: qa)]),
      .init(id: "draft", statement: field("The coefficient is 42 W/(m K) at 20 °C.", qa),
        conceptIDs: [concept.id], evidence: [.init(evidence: qa)], state: .draft)
    ]
    var records: [String: WikiKnowledgeAssertionRecord] = [:]
    for claim in claims {
      let plan = try await f.workspace.prepareKnowledgeAssertion(claim, operationID: UUID())
      _ = try await f.workspace.executeKnowledgeAssertion(plan)
      records[claim.id] = try await f.workspace.readKnowledgeAssertion(id: claim.id)
    }
    return records
  }

  /// Index/projection writes are allowed. Original files and durable approval,
  /// operation and receipt state must remain byte-for-byte unchanged.
  private func preservedFiles(_ f: KnowledgeFixture) throws -> [String: Data] {
    var files: [String: Data] = [:]
    let roots = [f.root] + ["ConceptOperations", "AssertionOperations", "OperationReceipts"].map {
      f.base.appendingPathComponent("State/" + $0)
    }
    for root in roots where FileManager.default.fileExists(atPath: root.path) {
      let children = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
      while let file = children?.nextObject() as? URL {
        if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
          files[file.path] = try Data(contentsOf: file)
        }
      }
    }
    return files
  }
}

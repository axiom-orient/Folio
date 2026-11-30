import Foundation
import Testing
import FolioKnowledge
import FolioKnowledgeApple

@Suite struct KnowledgeLookupTests {
  @Test func reviewedAliasesFindSavedInterpretationsWithoutModelsAndRespectScope() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    let original = "---\nid: book\n---\n# Material\nThe flux coefficient is 42 W per metre kelvin.\n"
    try f.write(original, path: "notes/book.md")
    try f.write("---\nid: other\n---\n# Weather\nUnrelated weather report.\n", path: "notes/other.md")
    let quote = try await evidence(f, documentID: "book")
    try await saveConcept(f, id: "thermal", name: "열전도율", aliases: ["thermal conductivity"], quote: quote)
    let accepted = claim(id: "saved", quote: quote, conceptID: "thermal")
    try await saveClaim(f, accepted)
    try await saveClaim(f, claim(id: "draft", quote: quote, conceptID: "thermal", state: .draft))
    let engine = WikiKnowledgeQuery(workspace: f.workspace)
    for question in ["열전도율 알려줘", "thermal conductivity"] {
      let result = try await engine.lookup(question, documentID: "book")
      #expect(!result.atomicSnapshot && !result.answer.semanticUsed)
      #expect(result.answer.concepts?.selectedConceptID == "thermal")
      #expect(result.answer.evidence == [quote])
      #expect(result.assertions?.complete == true)
      #expect(result.assertions?.records.map(\.assertion) == [accepted])
      #expect(result.assertions?.records.first?.assertion.statement.origin == .interpretation)
    }
    let literal = try await engine.lookup("재료 해석")
    #expect(literal.answer.evidence.isEmpty)
    #expect(literal.assertions?.records.map(\.assertion.id) == [accepted.id])
    let outside = try await engine.lookup("재료 해석", documentID: "other")
    #expect(outside.answer.evidence.isEmpty && outside.assertions?.records.isEmpty == true)
    let unrelated = try await engine.lookup("galactic orchard routing")
    #expect(unrelated.answer.evidence.isEmpty && unrelated.assertions?.records.isEmpty == true)
    let record = try await f.workspace.readKnowledgeAssertion(id: accepted.id)
    let preview = try await f.workspace.previewSavedKnowledgeMarkdown(notePath: record.relativePath,
      noteRevision: record.revision, sourcePath: quote.source.relativePath, fragment: quote.location.savedCitationFragment)
    #expect(preview?.document.id == "book" && preview?.sectionID == quote.markdownReference?.sectionID)
    #expect(try await f.workspace.source(relativePath: "notes/book.md") == Data(original.utf8))
    try f.write(original.replacingOccurrences(of: "42", with: "43"), path: "notes/book.md")
    let stale = try await engine.lookup("재료 해석")
    #expect(stale.assertions?.records.isEmpty == true && stale.assertions?.complete == false)
    await f.workspace.close()
  }

  @Test func ambiguousNamesDoNotPublishClaimsUntilTheCallerChooses() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    for id in ["mechanics", "statistics"] {
      try f.write("---\nid: \(id)\n---\n# Record\nAn original measurement for \(id).\n", path: "notes/\(id).md")
      let quote = try await evidence(f, documentID: id)
      try await saveConcept(f, id: id + "-concept", name: "모멘트", quote: quote)
      try await saveClaim(f, claim(id: id + "-claim", quote: quote, conceptID: id + "-concept"))
    }
    let engine = WikiKnowledgeQuery(workspace: f.workspace)
    let ambiguous = try await engine.lookup("모멘트")
    #expect(ambiguous.answer.concepts?.isAmbiguous == true && ambiguous.assertions == nil)
    let selected = try await engine.lookup("모멘트", conceptID: "mechanics-concept")
    #expect(selected.assertions?.records.map(\.assertion.id) == ["mechanics-claim"])
    let scoped = try await engine.lookup("모멘트", documentID: "statistics")
    #expect(scoped.assertions?.records.map(\.assertion.id) == ["statistics-claim"])
    await #expect(throws: WikiError.changedSource) {
      try await engine.lookup("모멘트", documentID: "statistics", conceptID: "mechanics-concept")
    }
    await f.workspace.close()
  }

  @Test(.timeLimit(.minutes(1))) func recordChangedDuringModelAwaitCannotPublishTheOldAcceptedClaim() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try f.write("---\nid: book\n---\n# Record\nAn original measurement.\n", path: "notes/book.md")
    let quote = try await evidence(f, documentID: "book")
    let saved = claim(id: "saved", quote: quote)
    try await saveClaim(f, saved)
    let relevance = LookupRelevance()
    let embedding = LookupEmbedding()
    let policy = try WikiSemanticSearchPolicy(identifier: "test.lookup.policy", embeddingIdentifier: embedding.identifier,
      relevanceIdentifier: relevance.identifier, dimensions: 2, minimumCandidateSimilarity: 0.75,
      minimumRelevanceScore: 0, maximumRelevanceGap: 1, minimumSimilarity: 0.8, maximumScoreGap: 0.1)
    let engine = WikiKnowledgeQuery(workspace: f.workspace, embedding: embedding, relevance: relevance, policy: policy)
    let pending = Task { try await engine.lookup("재료 해석", useSemantic: true) }
    await relevance.waitForEntry()
    await #expect(throws: WikiError.self) { try await engine.lookup("다른 질문") }
    let record = try await f.workspace.readKnowledgeAssertion(id: saved.id)
    let replacement = claim(id: saved.id, quote: quote, state: .draft)
    let plan = try await f.workspace.prepareKnowledgeAssertion(replacement, relativePath: record.relativePath,
      expectedRevision: record.revision, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeAssertion(plan)
    await relevance.resume()
    await #expect(throws: WikiError.changedSource) { try await pending.value }
    #expect(try await f.workspace.readKnowledgeAssertion(id: saved.id).assertion.state == .draft)
    await f.workspace.close()
  }

  private func evidence(_ f: KnowledgeFixture, documentID: String) async throws -> WikiKnowledgeEvidence {
    let source = try #require(try await f.workspace.knowledgeInventory().sources.first { $0.documentID == documentID })
    return try #require(try await f.workspace.knowledgeBlocks(for: source).evidence.first)
  }
  private func saveConcept(_ f: KnowledgeFixture, id: String, name: String, aliases: [String] = [],
    quote: WikiKnowledgeEvidence) async throws {
    let value = WikiKnowledgeConcept(id: id, labels: [.init(language: "ko", preferred: name, aliases: aliases)],
      mentions: [.init(evidence: quote)])
    let plan = try await f.workspace.prepareKnowledgeConcept(value, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeConcept(plan)
  }
  private func claim(id: String, quote: WikiKnowledgeEvidence, conceptID: String? = nil,
    state: WikiKnowledgeAssertion.State = .accepted) -> WikiKnowledgeAssertion {
    .init(id: id, statement: .init(text: "재료 해석", citations: [.init(evidenceID: quote.id, quote: quote.text)],
      origin: .interpretation), conceptIDs: conceptID.map { [$0] } ?? [], evidence: [.init(evidence: quote)], state: state)
  }
  private func saveClaim(_ f: KnowledgeFixture, _ claim: WikiKnowledgeAssertion) async throws {
    let plan = try await f.workspace.prepareKnowledgeAssertion(claim, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeAssertion(plan)
  }
}

private struct LookupEmbedding: WikiSemanticEmbedding {
  let identifier = "test.lookup.embedding"
  let dimensions = 2
  func vector(for text: String, role: WikiSemanticRole) async throws -> [Double] { [1, 0] }
}
private actor LookupRelevance: WikiSemanticRelevance {
  nonisolated let identifier = "test.lookup.relevance"
  private var entered = false
  private var entry: CheckedContinuation<Void, Never>?
  private var pending: CheckedContinuation<Void, Never>?
  func scores(query: String, passages: [String]) async throws -> [Double?] {
    entered = true; entry?.resume(); entry = nil
    await withCheckedContinuation { pending = $0 }
    return passages.map { _ in 1 }
  }
  func waitForEntry() async {
    if !entered { await withCheckedContinuation { entry = $0 } }
  }
  func resume() { pending?.resume(); pending = nil }
}

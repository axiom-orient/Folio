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

  @Test func adoptedPoolCorrectionKeepsOriginHistoryAndAmbiguousBranchesOutOfLookup() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try f.write("---\nid: rules\n---\n# 수영장\n토요일 15시는 회원만 수영할 수 있다.\n", path: "notes/rules.md")
    let quote = try await evidence(f, documentID: "rules")
    let engine = WikiKnowledgeQuery(workspace: f.workspace)
    let origin = KnowledgeProvenance(origin: .modelProposal, providerID: "fixture/test",
      inputDigest: String(repeating: "a", count: 64))
    for (id, statement) in [("old", "주말 수영 제외"), ("new", "주말 수영은 회원만 가능"), ("fork", "주말 수영 보류")] {
      let value = WikiKnowledgeAssertion(id: id,
        statement: .init(text: statement, citations: [.init(evidenceID: quote.id, quote: quote.text)], origin: .interpretation),
        evidence: [.init(evidence: quote)], form: id == "old" ? nil : .text, provenance: origin,
        revises: id == "old" ? nil : .init(kind: .assertion, recordID: "old"))
      let review = try await f.workspace.knowledgeGraphReview(for: value)
      let plan = try await f.workspace.prepareKnowledgeAssertion(value, graphReview: review, operationID: UUID())
      _ = try await f.workspace.executeKnowledgeAssertion(plan)
      let current = try await engine.lookup("주말 수영")
      let records = try #require(current.assertions)
      if id == "fork" {
        #expect(!records.complete && records.records.isEmpty)
      } else {
        #expect(records.records.map(\.assertion.id) == [id])
        #expect(records.records.first?.assertion.provenance == origin)
      }
      if id == "new" {
        #expect(try await engine.lookup("주말 수영 제외").assertions?.records.isEmpty == true)
        #expect(try await f.workspace.matchingKnowledgeAssertion(value)?.assertion.id == id)
      }
    }
    #expect(try await f.workspace.knowledgeAssertionInventory().records.count == 3)
    await f.workspace.close()
  }

  @Test func explicitCorrectionAfterEditionChangeSurvivesReopenWithoutRebindingOldQuote() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    func replace(_ rule: String) throws {
      try f.write("---\nid: pool\n---\n# 수영장\n" + rule + "\n", path: "notes/pool.md")
    }
    try replace("토요일은 회원만 입장")
    let first = try await evidence(f, documentID: "pool")
    let old = WikiKnowledgeAssertion(id: "prior",
      statement: .init(text: "토요일 비회원은 입장 불가",
        citations: [.init(evidenceID: first.id, quote: first.text)], origin: .interpretation),
      evidence: [.init(evidence: first)])
    try await saveClaim(f, old)
    #expect(try await f.workspace.previousEditionAssertions(for: first).records.isEmpty)
    try replace("토요일 14시부터 비회원도 입장")
    let next = try await evidence(f, documentID: "pool")
    await #expect(throws: WikiError.changedSource) { try await f.workspace.previousEditionAssertions(for: first) }
    let options = try await f.workspace.previousEditionAssertions(for: next)
    #expect(options.records.map(\.assertion.id) == ["prior"])
    let claim = WikiKnowledgeAssertion(id: "latest",
      statement: .init(text: "토요일 비회원은 14시부터 입장 가능",
        citations: [.init(evidenceID: next.id, quote: next.text)], origin: .interpretation),
      evidence: [.init(evidence: next)], form: .text, revises: .init(kind: .assertion, recordID: old.id))
    let review = try await f.workspace.knowledgeGraphReview(for: claim)
    let op = UUID()
    let plan = try await f.workspace.prepareKnowledgeAssertion(claim, graphReview: review, operationID: op)
    _ = try await f.workspace.executeKnowledgeAssertion(plan)
    await f.workspace.close()
    let reopened = try WikiWorkspace(root: f.root, localStateDirectory: f.base.appendingPathComponent("State"))
    let receipt = try await reopened.knowledgeAssertionOperationStatus(operationID: op)
    #expect(receipt.sourceObserved && receipt.assertionID == "latest")
    #expect(try await reopened.previousEditionAssertions(for: next).records.isEmpty)
    #expect(try await reopened.readKnowledgeEvidence(next) == next.text)
    await #expect(throws: WikiError.changedSource) { try await reopened.readKnowledgeEvidence(first) }
    let history = try await reopened.knowledgeGraphInventory()
    #expect(history.assertions.count == 2)
    #expect(history.assertions.first { $0.assertion.id == "prior" }?.assertion.allEvidence == [first])
    #expect(try await WikiKnowledgeQuery(workspace: reopened).lookup("토요일 비회원").assertions?.records.map(\.assertion.id) == ["latest"])
    await reopened.close()
  }

  @Test func anOldClaimCannotConsumeTheOnlyResultSlot() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try f.write("---\nid: rule\n---\n# Rule\nPool hours changed.\n", path: "notes/rule.md")
    let quote = try await evidence(f, documentID: "rule")
    let first = claim(id: "a-old", quote: quote)
    try await saveClaim(f, first)
    let next = WikiKnowledgeAssertion(id: "z-current",
      statement: .init(text: "재료 해석 정정", citations: [.init(evidenceID: quote.id, quote: quote.text)], origin: .interpretation),
      evidence: [.init(evidence: quote)], form: .text, revises: .init(kind: .assertion, recordID: first.id))
    let review = try await f.workspace.knowledgeGraphReview(for: next)
    let plan = try await f.workspace.prepareKnowledgeAssertion(next, graphReview: review, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeAssertion(plan)
    let page = try await f.workspace.knowledgeAssertionInventory(query: "재료 해석", limit: 1, currentOnly: true)
    #expect(page.complete && page.records.map(\.assertion.id) == ["z-current"])
    await f.workspace.close()
  }

  @Test func conceptHistorySeparatesSupersededChangedAndForkedClaimsFromCurrentThoughts() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    let header = "---\nid: pool\n---\n# 입장\n"
    try f.write(header + "토요일 14시부터 비회원도 입장 가능\n", path: "notes/pool.md")
    let quote = try await evidence(f, documentID: "pool")
    let topic = WikiKnowledgeConcept(id: "topic", labels: [.init(language: "ko", preferred: "수영장")],
      mentions: [], nodeKind: .concept, provenance: .init(origin: .userAuthored))
    _ = try await f.workspace.executeKnowledgeConcept(f.workspace.prepareKnowledgeConcept(topic, operationID: UUID()))
    let thought = WikiKnowledgeAssertion(id: "plan", statement: .init(text: "토요일 15시에 가겠다", citations: [], origin: .unquoted),
      conceptIDs: ["topic"], evidence: [], form: .text, provenance: .init(origin: .userAuthored))
    try await saveClaim(f, thought)
    func add(_ id: String, _ text: String, replacing old: String? = nil) async throws {
      let value = WikiKnowledgeAssertion(id: id,
        statement: .init(text: text, citations: [.init(evidenceID: quote.id, quote: quote.text)], origin: .interpretation),
        conceptIDs: ["topic"], evidence: [.init(evidence: quote)], form: .text,
        revises: old.map { .init(kind: .assertion, recordID: $0) })
      let review = try await f.workspace.knowledgeGraphReview(for: value)
      let plan = try await f.workspace.prepareKnowledgeAssertion(value, graphReview: review, operationID: UUID())
      _ = try await f.workspace.executeKnowledgeAssertion(plan)
    }
    try await add("a", "주말 수영 제외")
    try await add("b", "주말 수영 14시부터 가능", replacing: "a")
    let latest = try await f.workspace.knowledgeContext("수영장")
    #expect(latest.complete && Set(latest.currentClaims.map(\.id)) == ["b", "plan"])
    #expect(latest.inventory?.reviewState(for: "a") == .superseded)
    #expect(latest.inventory?.reviewState(for: "b") == .verified)
    #expect(latest.inventory?.reviewState(for: "plan") == .unquoted)
    #expect(try await f.workspace.knowledgeGraphNodes(query: "15시").nodes.map(\.reference.recordID) == ["plan"])
    try f.write(header + "휴장\n", path: "notes/pool.md")
    let changed = try await f.workspace.knowledgeContext("수영장")
    #expect(!changed.complete && changed.currentClaims == [thought])
    #expect(changed.inventory?.reviewState(for: "b") == .changed)
    #expect(changed.claims.count == 3)
    try f.write(header + "토요일 14시부터 비회원도 입장 가능\n", path: "notes/pool.md")
    try await add("c", "주말 수영 보류", replacing: "a")
    let ambiguous = try await f.workspace.knowledgeContext("수영장")
    #expect(!ambiguous.complete && ambiguous.currentClaims == [thought])
    #expect(["a", "b", "c"].allSatisfy { ambiguous.inventory?.reviewState(for: $0) == .forked })
    #expect(ambiguous.claims.count == 4)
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

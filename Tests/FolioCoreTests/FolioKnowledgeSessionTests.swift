import FolioOntology
import Foundation
import Testing
import FolioCore
import FolioKnowledge
import FolioKnowledgeApple

@MainActor
@Suite struct FolioKnowledgeSessionTests {
  @Test func hostSessionQueriesCurrentKnowledgeAndRevocationPreservesOriginal() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FolioKnowledgeSDK-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let root = directory.appendingPathComponent("source")
    try WikiWorkspace.create(at: root, name: "연구 자료")
    let bytes = Data("---\nid: research\ntitle: 연구\n---\n# 연구\n광합성은 빛 에너지를 이용한다.\n".utf8)
    let note = root.appendingPathComponent("notes/research.md")
    try bytes.write(to: note)
    let access = FolioSourceAccess()
    let configuration = try FolioConfiguration(stateDirectory: directory.appendingPathComponent("host"),
      namespace: "com.folio.tests.knowledge", sourceAccess: access)
    let session = FolioSession(configuration: configuration)
    try await session.openWorkspace(at: root)
    let coverage = try await session.prepareKnowledgeIndex()
    #expect(coverage.sourceCount == 1 && coverage.complete)
    let answer = try await session.knowledgeAnswer("광합성")
    let evidence = try #require(answer.evidence.first)
    #expect(evidence.text.contains("빛 에너지"))
    #expect(try await session.readKnowledgeEvidence(evidence) == evidence.text)
    let concept = WikiKnowledgeConcept(id: "photosynthesis", labels: [
      ConceptLabel(language: "ko", preferred: "광합성", aliases: ["photosynthesis"])
    ], mentions: [.init(evidence: evidence)])
    let operationID = UUID()
    let plan = try await session.prepareKnowledgeConcept(concept, operationID: operationID)
    let receipt = try await session.executeKnowledgeConcept(plan)
    let record = try await session.readKnowledgeConcept(id: concept.id)
    #expect(record.concept == concept && record.revision == receipt.sourceRevision)
    let status = try await session.knowledgeConceptOperationStatus(operationID: operationID)
    #expect(status.operation.state == .committed && status.sourceObserved && status.currentness == .current)
    let aliasAnswer = try await session.knowledgeAnswer("photosynthesis")
    #expect(aliasAnswer.evidence.contains { $0.id == evidence.id })
    #expect(!aliasAnswer.semanticUsed)
    let assertion = WikiKnowledgeAssertion(id: "light-energy", statement: .init(text: "광합성은 빛 에너지를 이용한다.",
      citations: [.init(evidenceID: evidence.id, quote: "광합성은 빛 에너지를 이용한다.")]),
      conceptIDs: [concept.id], evidence: [.init(evidence: evidence)])
    let assertionPlan = try await session.prepareKnowledgeAssertion(assertion, operationID: UUID())
    let assertionReceipt = try await session.executeKnowledgeAssertion(assertionPlan)
    #expect(try await session.readKnowledgeAssertion(id: assertion.id).revision == assertionReceipt.sourceRevision)
    let assertions = try await session.knowledgeAssertions(conceptID: concept.id, documentID: "research", query: "빛 에너지")
    #expect(assertions.complete && assertions.records.map(\.assertion.id) == [assertion.id])
    let lookup = try await session.knowledgeLookup("photosynthesis", documentID: "research")
    #expect(lookup.answer.concepts?.selectedConceptID == concept.id && !lookup.answer.semanticUsed)
    #expect(lookup.assertions?.records.map(\.assertion.id) == [assertion.id])
    let comparison = try await session.compareKnowledgeAssertions(conceptID: concept.id, documentID: "research")
    #expect(comparison.records.map(\.assertion.id) == [assertion.id] && !comparison.atomicSnapshot)
    #expect(try await session.knowledgeEvidenceContext(evidence).focus == evidence)
    #expect(try await session.knowledgeAssertionOperationStatus(operationID: assertionPlan.operationID).currentness == .current)
    await #expect(throws: WikiError.self) { try await session.proposeKnowledgeAssertions("광합성", evidence: [evidence]) }
    #expect(try await session.reviewKnowledgeAssertion(id: assertion.id).requiresConceptReview == false)
    let renamed = WikiKnowledgeConcept(id: concept.id, labels: [
      ConceptLabel(language: "ko", preferred: "광합성", aliases: ["photosynthesis", "광 에너지 이용"])
    ], mentions: [.init(evidence: evidence)])
    let rename = try await session.prepareKnowledgeConcept(renamed, relativePath: record.relativePath,
      expectedRevision: record.revision, operationID: UUID())
    _ = try await session.executeKnowledgeConcept(rename)
    await #expect(throws: WikiError.changedSource) { try await session.readKnowledgeAssertion(id: assertion.id) }
    let review = try await session.reviewKnowledgeAssertion(id: assertion.id)
    #expect(review.requiresConceptReview && review.record.assertion == assertion)
    #expect(review.conceptChanges.map(\.conceptID) == [concept.id])
    let rebound = try await session.prepareKnowledgeAssertion(review.record.assertion, relativePath: review.record.relativePath,
      expectedRevision: review.record.revision, expectedConceptRevisions: review.currentConceptRevisions, operationID: UUID())
    _ = try await session.executeKnowledgeAssertion(rebound)
    #expect(try await session.readKnowledgeAssertion(id: assertion.id).assertion == assertion)
    access.revoke()
    await #expect(throws: (any Error).self) { try await session.readKnowledgeEvidence(evidence) }
    await #expect(throws: (any Error).self) { try await session.knowledgeAnswer("광합성") }
    await #expect(throws: FolioError.accountUnavailable) { try await session.knowledgeLookup("광합성") }
    await #expect(throws: (any Error).self) { try await session.readKnowledgeConcept(id: concept.id) }
    await #expect(throws: (any Error).self) { try await session.knowledgeConceptOperationStatus(operationID: operationID) }
    await #expect(throws: (any Error).self) { try await session.executeKnowledgeConcept(plan) }
    await #expect(throws: (any Error).self) { try await session.readKnowledgeAssertion(id: assertion.id) }
    await #expect(throws: (any Error).self) { try await session.reviewKnowledgeAssertion(id: assertion.id) }
    await #expect(throws: (any Error).self) { try await session.knowledgeAssertions() }
    await #expect(throws: FolioError.accountUnavailable) { try await session.compareKnowledgeAssertions(conceptID: concept.id) }
    await #expect(throws: FolioError.accountUnavailable) { try await session.knowledgePDFStructure(evidence) }
    await #expect(throws: (any Error).self) { try await session.executeKnowledgeAssertion(assertionPlan) }
    await #expect(throws: (any Error).self) { try await session.knowledgeAssertionOperationStatus(operationID: assertionPlan.operationID) }
    #expect(try Data(contentsOf: note) == bytes)
    try await session.close()
    await #expect(throws: FolioError.noWorkspace) { try await session.readKnowledgeEvidence(evidence) }
  }

  @Test func hostSelectedModelsAreOptInAndSemanticSearchKeepsTheSelectedSource() async throws {
    let f = try SDKKnowledgeSearchFixture()
    defer { f.remove() }
    let embedding = SDKSearchEmbedding()
    let relevance = SDKSearchRelevance()
    let configuration = try FolioConfiguration(stateDirectory: f.directory.appendingPathComponent("host"),
      namespace: "com.folio.tests.search-options", knowledgeSearchProviders:
        .init(embedding: embedding, relevance: relevance, policy: sdkSearchPolicy()))
    let session = FolioSession(configuration: configuration)
    try await session.openWorkspace(at: f.root)
    let keyword = try await session.knowledgeAnswer("광합성")
    #expect(!keyword.semanticUsed && !keyword.evidence.isEmpty)
    #expect(await embedding.calls == 0)
    #expect(await relevance.passages.isEmpty)

    let answer = try await session.knowledgeAnswer("식물이 햇빛으로 양분을 만드는 과정", documentID: "research",
      useSemantic: true)
    #expect(answer.semanticUsed && !answer.evidence.isEmpty)
    #expect(answer.coverage.sourceCount == 1)
    #expect(answer.evidence.allSatisfy { $0.source.documentID == "research" })
    #expect(await embedding.calls > 0)
    let passages = await relevance.passages
    #expect(!passages.isEmpty && !passages.contains { $0.contains("수증기") })
    #expect(try Data(contentsOf: f.note) == f.original)
    try await session.close()
    #expect(await embedding.releases == 1)
    #expect(await relevance.releases == 1)
  }

  @Test func semanticSearchWithoutHostModelsFailsExplicitlyAndLeavesKeywordSearchUsable() async throws {
    let f = try SDKKnowledgeSearchFixture()
    defer { f.remove() }
    let configuration = try FolioConfiguration(stateDirectory: f.directory.appendingPathComponent("host"),
      namespace: "com.folio.tests.search-unconfigured")
    let session = FolioSession(configuration: configuration)
    try await session.openWorkspace(at: f.root)
    do {
      _ = try await session.knowledgeAnswer("광합성", useSemantic: true)
      Issue.record("Meaning search requires the host to select both model stages.")
    } catch WikiError.unavailable(_) {}
    let answer = try await session.knowledgeAnswer("광합성")
    #expect(!answer.semanticUsed && !answer.evidence.isEmpty)
    #expect(try Data(contentsOf: f.note) == f.original)
    try await session.close()
  }

  @Test func semanticSearchRejectsRevokedAdmissionAfterTheHostModelWait() async throws {
    let f = try SDKKnowledgeSearchFixture()
    defer { f.remove() }
    let access = FolioSourceAccess()
    let relevance = SDKSearchRelevance(held: true)
    let configuration = try FolioConfiguration(stateDirectory: f.directory.appendingPathComponent("host"),
      namespace: "com.folio.tests.search-revoked", sourceAccess: access,
      knowledgeSearchProviders: .init(embedding: SDKSearchEmbedding(), relevance: relevance, policy: sdkSearchPolicy()))
    let session = FolioSession(configuration: configuration)
    try await session.openWorkspace(at: f.root)
    let pending = Task { try await session.knowledgeAnswer("광합성", useSemantic: true) }
    await relevance.waitForEntry()
    access.revoke()
    await relevance.resume()
    await #expect(throws: FolioError.accountUnavailable) { try await pending.value }
    #expect(try Data(contentsOf: f.note) == f.original)
    try await session.close()
  }
}

private func sdkSearchPolicy() throws -> WikiSemanticSearchPolicy {
  try .init(identifier: "folio-sdk-test.policy-v1", embeddingIdentifier: "folio-sdk-test.embedding",
    relevanceIdentifier: "folio-sdk-test.relevance", dimensions: 2,
    minimumCandidateSimilarity: 0.75, minimumRelevanceScore: -3, maximumRelevanceGap: 2,
    minimumSimilarity: 0.83, maximumScoreGap: 0.015)
}

private struct SDKKnowledgeSearchFixture {
  let directory: URL
  let root: URL
  let note: URL
  let original = Data("---\nid: research\ntitle: 연구\n---\n# 연구\n광합성은 빛 에너지를 이용한다.\n".utf8)

  init() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("FolioKnowledgeSDK-" + UUID().uuidString)
    root = directory.appendingPathComponent("source")
    note = root.appendingPathComponent("notes/research.md")
    try WikiWorkspace.create(at: root, name: "검색 옵션")
    try original.write(to: note)
    try Data("---\nid: weather\ntitle: 날씨\n---\n# 날씨\n대기 중 수증기가 응결하면 비가 내린다.\n".utf8)
      .write(to: root.appendingPathComponent("notes/weather.md"))
  }

  func remove() { try? FileManager.default.removeItem(at: directory) }
}

/// Deterministic routing probes, not a model-quality qualification.
private actor SDKSearchEmbedding: WikiSemanticEmbedding {
  nonisolated let identifier = "folio-sdk-test.embedding"
  nonisolated let dimensions = 2
  private(set) var calls = 0
  private(set) var releases = 0

  func vector(for text: String, role: WikiSemanticRole) -> [Double] {
    calls += 1
    return [1, 0]
  }
  func releaseResources() { releases += 1 }
}

private actor SDKSearchRelevance: WikiSemanticRelevance {
  nonisolated let identifier = "folio-sdk-test.relevance"
  private let held: Bool
  private var entered = false
  private var entry: CheckedContinuation<Void, Never>?
  private var pending: CheckedContinuation<Void, Never>?
  private(set) var passages: [String] = []
  private(set) var releases = 0

  init(held: Bool = false) { self.held = held }
  func scores(query: String, passages: [String]) async -> [Double?] {
    self.passages = passages
    entered = true; entry?.resume(); entry = nil
    if held { await withCheckedContinuation { pending = $0 } }
    return passages.map { _ in 1 }
  }
  func waitForEntry() async {
    if entered { return }
    await withCheckedContinuation { entry = $0 }
  }
  func resume() { pending?.resume(); pending = nil }
  func releaseResources() { releases += 1 }
}

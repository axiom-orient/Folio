import Foundation
import Testing
import FolioKnowledge
@testable import FolioKnowledgeApple

@Suite(.serialized)
struct SemanticSearchPolicyTests {
  @Test(arguments: ["missing", "embedding", "relevance", "dimension"])
  func unknownOrMismatchedPolicyStopsBeforePreparationOrModelCalls(kind: String) async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let original = "---\nid: a\n---\n# Alpha\nalpha original policy evidence.\n"
    try fixture.write(original, path: "notes/a.md")
    let embedding = PolicyEmbedding(); let relevance = PolicyRelevance()
    let policy: WikiSemanticSearchPolicy? = if kind == "missing" { nil } else {
      try WikiSemanticSearchPolicy(identifier: "test.calibration.v1",
        embeddingIdentifier: kind == "embedding" ? "another-embedding" : embedding.identifier,
        relevanceIdentifier: kind == "relevance" ? "another-relevance" : relevance.identifier,
        dimensions: kind == "dimension" ? 3 : 2, minimumCandidateSimilarity: 0.75,
        minimumRelevanceScore: -3, maximumRelevanceGap: 2, minimumSimilarity: 0.83, maximumScoreGap: 0.015)
    }
    let knowledge = WikiKnowledgeQuery(workspace: fixture.workspace, embedding: embedding, relevance: relevance, policy: policy)
    await #expect(throws: WikiError.self) { try await knowledge.answer("alpha", useSemantic: true) }
    let local = WikiLocalSemanticSearch(embedding: embedding, relevance: relevance, policy: policy)
    await #expect(throws: WikiError.self) { try await local.search(workspace: fixture.workspace, query: "alpha") }
    #expect(try await fixture.workspace.projection.knowledgeDocuments().isEmpty)
    #expect(await embedding.callCount() == 0)
    #expect(await relevance.callCount() == 0)
    // An unusable semantic configuration cannot disable the lexical path.
    let lexical = try await knowledge.answer("alpha")
    #expect(!lexical.semanticUsed && !lexical.evidence.isEmpty)
    #expect(await embedding.callCount() == 0)
    #expect(await relevance.callCount() == 0)
    #expect(try String(contentsOf: fixture.root.appendingPathComponent("notes/a.md"), encoding: .utf8) == original)
    await fixture.workspace.close()
  }

  @Test func changingCriteriaWithTheSamePolicyNameCannotReuseEitherVectorCache() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let original = "---\nid: a\n---\n# Alpha\nalpha original policy evidence.\n"
    try fixture.write(original, path: "notes/a.md")
    let embedding = PolicyEmbedding(); let relevance = PolicyRelevance()
    let firstPolicy = try semanticTestPolicy(embedding: embedding, relevance: relevance)
    let nextPolicy = try semanticTestPolicy(embedding: embedding, relevance: relevance, minimumRelevanceScore: 3)
    #expect(firstPolicy.identifier == nextPolicy.identifier)
    #expect(try firstPolicy.fingerprint != nextPolicy.fingerprint)

    let query = WikiKnowledgeQuery(workspace: fixture.workspace, embedding: embedding, relevance: relevance, policy: firstPolicy)
    #expect(try await query.answer("alpha", useSemantic: true).evidence.count == 1)
    let firstPassages = await embedding.passageCount()
    #expect(try await query.answer("alpha", useSemantic: true).evidence.count == 1)
    #expect(await embedding.passageCount() == firstPassages)
    let firstRows = try await fixture.workspace.projection.knowledgeBlockPage()
    let changedQuery = WikiKnowledgeQuery(workspace: fixture.workspace, embedding: embedding, relevance: relevance, policy: nextPolicy)
    #expect(try await changedQuery.answer("alpha", useSemantic: true).evidence.isEmpty)
    let nextRows = try await fixture.workspace.projection.knowledgeBlockPage()
    #expect(firstRows.map(\.block.vectorModelID) != nextRows.map(\.block.vectorModelID))
    #expect(await embedding.passageCount() > firstPassages)

    let local = WikiLocalSemanticSearch(embedding: embedding, relevance: relevance, policy: firstPolicy)
    let first = try await local.search(workspace: fixture.workspace, query: "alpha")
    #expect(first.matches.count == 1 && first.indexedSections > 0)
    let warm = try await local.search(workspace: fixture.workspace, query: "alpha")
    #expect(warm.cachedSections == warm.indexedSections)
    let changedLocal = WikiLocalSemanticSearch(embedding: embedding, relevance: relevance, policy: nextPolicy)
    let next = try await changedLocal.search(workspace: fixture.workspace, query: "alpha")
    #expect(next.matches.isEmpty && next.cachedSections == 0 && next.modelID != first.modelID)
    #expect(try String(contentsOf: fixture.root.appendingPathComponent("notes/a.md"), encoding: .utf8) == original)
    await fixture.workspace.close()
  }

  @Test func customRelationProposalsRequireTheirOwnCalibrationAndPreserveSources() async throws {
    let fixture = try await proposalFixture(); defer { fixture.remove() }
    let sources = try ["notes/a.md", "notes/b.md", "_ontology.md"].map { path in
      (path, try Data(contentsOf: fixture.root.appendingPathComponent(path)))
    }
    let embedding = RelationPolicyEmbedding()
    let unqualified = try semanticTestPolicy(embedding: embedding)
    let service = WikiSearchService(workspace: fixture.workspace, workspaceID: fixture.workspace.workspaceID,
      localSemanticEmbedding: embedding, localSemanticPolicy: unqualified)
    await #expect(throws: WikiError.self) { try await service.suggestRelations(documentID: "a", predicate: "related") }
    #expect(await embedding.callCount() == 0)
    #expect(!FileManager.default.fileExists(atPath: fixture.base.appendingPathComponent("State/RelationProposals").path))

    // The fake pair scores 0.9: E5's old fixed 0.88 would wrongly admit the
    // candidate under this custom model's stricter declared relation criterion.
    let strict = try semanticTestPolicy(embedding: embedding, minimumRelationSimilarity: 0.95)
    let strictService = WikiSearchService(workspace: fixture.workspace, workspaceID: fixture.workspace.workspaceID,
      localSemanticEmbedding: embedding, localSemanticPolicy: strict)
    #expect(try await strictService.suggestRelations(documentID: "a", predicate: "related").isEmpty)
    #expect(await embedding.callCount() > 0)

    let qualified = try semanticTestPolicy(embedding: embedding, minimumRelationSimilarity: 0.89)
    let qualifiedService = WikiSearchService(workspace: fixture.workspace, workspaceID: fixture.workspace.workspaceID,
      localSemanticEmbedding: embedding, localSemanticPolicy: qualified)
    let proposals = try await qualifiedService.suggestRelations(documentID: "a", predicate: "related")
    let proposal = try #require(proposals.first)
    #expect(proposals.count == 1 && proposal.target.documentID == "b")
    let fingerprint = try qualified.fingerprint
    #expect(proposal.modelID.contains(fingerprint))
    for (path, bytes) in sources { #expect(try Data(contentsOf: fixture.root.appendingPathComponent(path)) == bytes) }
    await fixture.workspace.close()
  }

  @Test func sharedRankingPreservesBoundaryAndTieOrderAndRejectsMalformedScores() throws {
    let policy = WikiSemanticSearchPolicy.folioE5MiniLM
    #expect(try policy.rankedRelevanceIndices([nil, -3, -3.00001, 0, 0, -2, -2.00001], expectedCount: 7) == [3, 4, 5])
    #expect(try policy.rankedRelevanceIndices([-3, -3.00001, nil], expectedCount: 3) == [0])
    #expect(throws: WikiError.self) { try policy.rankedRelevanceIndices([.nan], expectedCount: 1) }
    #expect(throws: WikiError.self) { try policy.rankedRelevanceIndices([.infinity], expectedCount: 1) }
    #expect(throws: WikiError.self) { try policy.rankedRelevanceIndices([], expectedCount: 1) }
    #expect(throws: WikiError.self) {
      try WikiSemanticSearchPolicy(identifier: "invalid.v1", embeddingIdentifier: "embedding", relevanceIdentifier: "relevance",
        dimensions: 2, minimumCandidateSimilarity: .nan, minimumRelevanceScore: -3, maximumRelevanceGap: 2,
        minimumSimilarity: 0.83, maximumScoreGap: 0.015)
    }
  }
}

private actor PolicyEmbedding: WikiSemanticEmbedding {
  nonisolated let identifier = "test-policy-embedding.v1"
  nonisolated let dimensions = 2
  private var calls = 0
  private var passages = 0
  func vector(for text: String, role: WikiSemanticRole) async throws -> [Double] {
    calls += 1
    if case .passage = role { passages += 1 }
    return [1, 0]
  }
  func callCount() -> Int { calls }
  func passageCount() -> Int { passages }
}

private actor PolicyRelevance: WikiSemanticRelevance {
  nonisolated let identifier = "test-policy-relevance.v1"
  private var calls = 0
  func scores(query: String, passages: [String]) async throws -> [Double?] {
    calls += 1
    return passages.map { _ in 2 }
  }
  func callCount() -> Int { calls }
}

private actor RelationPolicyEmbedding: WikiSemanticEmbedding {
  nonisolated let identifier = "test-relation-policy-embedding.v1"
  nonisolated let dimensions = 2
  private var calls = 0
  func vector(for text: String, role: WikiSemanticRole) async throws -> [Double] {
    calls += 1
    return text.contains("Stopping parallel work") ? [0.9, sqrt(1 - 0.9 * 0.9)] : [1, 0]
  }
  func callCount() -> Int { calls }
}

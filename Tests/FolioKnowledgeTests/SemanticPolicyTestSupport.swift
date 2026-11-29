import FolioKnowledgeApple

/// Test providers explicitly opt into the old numeric criteria. Their identities
/// are never implicitly admitted by the production preset.
func semanticTestPolicy(embedding: any WikiSemanticEmbedding,
  relevance: (any WikiSemanticRelevance)? = nil, minimumRelevanceScore: Double = -3,
  minimumRelationSimilarity: Double? = nil
) throws -> WikiSemanticSearchPolicy {
  try WikiSemanticSearchPolicy(identifier: "test.calibration.v1", embeddingIdentifier: embedding.identifier,
    relevanceIdentifier: relevance?.identifier, dimensions: embedding.dimensions,
    minimumCandidateSimilarity: 0.75, minimumRelevanceScore: minimumRelevanceScore,
    maximumRelevanceGap: 2, minimumSimilarity: 0.83, maximumScoreGap: 0.015,
    minimumRelationSimilarity: minimumRelationSimilarity)
}

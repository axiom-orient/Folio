import FolioKnowledgeApple

/// Host-selected models for opt-in meaning search. Both stages are required;
/// neither gains source access, write authority or permission to approve edits.
/// The default SDK configuration installs no model and performs keyword search.
/// Sessions release model resources when switching or closing a workspace;
/// providers remain host-owned and must support later reuse after release.
public struct FolioKnowledgeSearchProviders: Sendable {
  public let embedding: any WikiSemanticEmbedding
  public let relevance: any WikiSemanticRelevance
  public let policy: WikiSemanticSearchPolicy?

  public init(embedding: any WikiSemanticEmbedding, relevance: any WikiSemanticRelevance,
    policy: WikiSemanticSearchPolicy? = nil) {
    self.embedding = embedding
    self.relevance = relevance
    self.policy = policy
  }
}

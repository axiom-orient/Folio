import Foundation
import FolioKnowledge

/// Model-bound acceptance criteria chosen by the host, not a probability of truth.
/// A policy is valid only for its exact model revisions and embedding dimension.
public struct WikiSemanticSearchPolicy: Encodable, Hashable, Sendable {
  public let identifier: String
  public let embeddingIdentifier: String
  public let relevanceIdentifier: String?
  public let dimensions: Int
  public let minimumCandidateSimilarity: Double
  public let minimumRelevanceScore: Double
  public let maximumRelevanceGap: Double
  public let minimumSimilarity: Double
  public let maximumScoreGap: Double
  /// Similarity search alone does not qualify a model to propose associations.
  public let minimumRelationSimilarity: Double?

  /// The existing Folio E5/MiniLM calibration. Expected identities deliberately
  /// remain independent of the runtime providers: a new model needs new calibration.
  public static let folioE5MiniLM = Self(folioPreset: ())

  /// Custom models must supply their own explicit calibration and stable revision.
  /// This constructor validates the shape; the host remains responsible for quality.
  public init(identifier: String, embeddingIdentifier: String, relevanceIdentifier: String?,
    dimensions: Int, minimumCandidateSimilarity: Double, minimumRelevanceScore: Double,
    maximumRelevanceGap: Double, minimumSimilarity: Double, maximumScoreGap: Double,
    minimumRelationSimilarity: Double? = nil
  ) throws {
    guard Self.valid(identifier), Self.valid(embeddingIdentifier),
      relevanceIdentifier.map(Self.valid) ?? true, (1...2_048).contains(dimensions),
      minimumCandidateSimilarity.isFinite, (-1...1).contains(minimumCandidateSimilarity),
      minimumSimilarity.isFinite, (-1...1).contains(minimumSimilarity),
      minimumRelevanceScore.isFinite, maximumRelevanceGap.isFinite, maximumRelevanceGap >= 0,
      maximumScoreGap.isFinite, (0...2).contains(maximumScoreGap),
      minimumRelationSimilarity.map({ $0.isFinite && (-1...1).contains($0) }) ?? true else {
      throw WikiError.invalidSource("검색 정책의 모델 식별자·차원·판정 기준을 확인해 주세요.")
    }
    self.identifier = identifier; self.embeddingIdentifier = embeddingIdentifier
    self.relevanceIdentifier = relevanceIdentifier; self.dimensions = dimensions
    self.minimumCandidateSimilarity = minimumCandidateSimilarity
    self.minimumRelevanceScore = minimumRelevanceScore; self.maximumRelevanceGap = maximumRelevanceGap
    self.minimumSimilarity = minimumSimilarity; self.maximumScoreGap = maximumScoreGap
    self.minimumRelationSimilarity = minimumRelationSimilarity
  }

  /// Includes every declared criterion, even if a caller reuses a policy name.
  public var fingerprint: String {
    get throws {
      let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
      return "folio.semantic.policy.v1." + SourceDigest.sha256(try encoder.encode(self))
    }
  }

  package static func resolve(_ requested: Self?, embedding: any WikiSemanticEmbedding,
    relevance: (any WikiSemanticRelevance)?, purpose: WikiSemanticPurpose
  ) throws -> Self {
    let policy = requested ?? .folioE5MiniLM
    guard embedding.identifier == policy.embeddingIdentifier, embedding.dimensions == policy.dimensions,
      purpose != .retrieval || (relevance != nil && relevance?.identifier == policy.relevanceIdentifier) else {
      throw WikiError.unavailable("검색 모델에 맞는 판정 정책이 설정되지 않았습니다. 모델 식별자와 차원을 확인해 주세요.")
    }
    return policy
  }

  /// Input order resolves equal scores. Both callers already order their pool
  /// deterministically (RRF order, or cosine then source identity respectively).
  package func rankedRelevanceIndices(_ scores: [Double?], expectedCount: Int) throws -> [Int] {
    guard scores.count == expectedCount, scores.compactMap({ $0 }).allSatisfy(\.isFinite) else {
      throw WikiError.invalidSource("Invalid relevance scores.")
    }
    var ranked = scores.enumerated().compactMap { index, score -> (index: Int, score: Double)? in
      guard let score, score >= minimumRelevanceScore else { return nil }
      return (index, score)
    }
    ranked.sort { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
    if let best = ranked.first?.score { ranked.removeAll { $0.score < best - maximumRelevanceGap } }
    return ranked.map(\.index)
  }

  private static func valid(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 512 && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
      && !value.contains(where: { $0.isNewline || $0 == "\0" })
  }

  private init(folioPreset: Void) {
    identifier = "folio.e5-minilm.calibration.v1"
    embeddingIdentifier = "multilingual-e5-small.int8.0a386d4aea14586b042c6e68a83acb6ff8d87970.tokens512.pool1.cpu"
    relevanceIdentifier = "mmarco-minilm.fp16.5a9d13a7359c70b5a6b4c90810b65536b2ac470e.pair512.cpu.v1"
    dimensions = 384
    minimumCandidateSimilarity = 0.75; minimumRelevanceScore = -3.0; maximumRelevanceGap = 2.0
    minimumSimilarity = 0.83; maximumScoreGap = 0.015
    minimumRelationSimilarity = 0.88
  }
}

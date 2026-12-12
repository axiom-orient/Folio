import Foundation
import FolioKnowledge

/// Read-only juxtaposition of accepted assertions for one explicitly selected
/// concept. Differences describe stored wording, never logical contradiction,
/// semantic equivalence, normalized units or a judgment of objective truth.
public struct WikiKnowledgeAssertionComparison: Sendable {
  public enum Facet: String, CaseIterable, Hashable, Sendable {
    case statement, polarity, conditions, value, unit, edition
  }

  public let conceptID: String
  public let documentID: String?
  public let records: [WikiKnowledgeAssertionRecord]
  /// Present values differ in exact UTF-8 text. Condition order is preserved;
  /// statement differences do not classify the statements as competing claims.
  /// An empty set can mean fewer than two records or unrecorded values. It is
  /// never a certificate of semantic equivalence or of describing the same fact.
  public let differingFacets: Set<Facet>
  /// At least one returned record does not state this facet. An empty condition
  /// list and unspecified caller polarity mean unrecorded, not unconditional/false.
  public let missingFacets: Set<Facet>
  public let diagnostics: [String]
  /// Completeness of this bounded enumeration/current-source processing, not
  /// semantic comparability or satisfaction of the caller's comparison question.
  public let complete: Bool
  /// Sources and records are checked in sequence, not in a multi-file transaction.
  public var atomicSnapshot: Bool { false }

  fileprivate init(conceptID: String, documentID: String?, inventory: WikiKnowledgeAssertionInventory) {
    self.conceptID = conceptID
    self.documentID = documentID
    records = inventory.records
    diagnostics = inventory.diagnostics
    complete = inventory.complete
    let assertions = records.map(\.assertion)
    var differences = Set<Facet>()
    var missing = Set<Facet>()
    if Self.rawTextDiffers(assertions.map(\.statement)) { differences.insert(.statement) }
    let polarities = assertions.map(\.polarity).filter { $0 != .unspecified }
    if Set(polarities).count > 1 { differences.insert(.polarity) }
    if assertions.contains(where: { $0.polarity == .unspecified }) { missing.insert(.polarity) }
    let conditions = assertions.map(\.conditions).filter { !$0.isEmpty }
    if let first = conditions.first, conditions.dropFirst().contains(where: { fields in
      fields.count != first.count || !zip(first, fields).allSatisfy { left, right in
        left.text.utf8.elementsEqual(right.text.utf8)
      }
    }) { differences.insert(.conditions) }
    if assertions.contains(where: { $0.conditions.isEmpty }) { missing.insert(.conditions) }
    let optionalFields: [(Facet, KeyPath<WikiKnowledgeAssertion, WikiKnowledgeAssertionText?>)] = [
      (.value, \.value), (.unit, \.unit), (.edition, \.edition)
    ]
    for (facet, field) in optionalFields {
      let values = assertions.compactMap { $0[keyPath: field] }
      if values.count != assertions.count { missing.insert(facet) }
      if Self.rawTextDiffers(values) { differences.insert(facet) }
    }
    differingFacets = differences
    missingFacets = missing
  }

  private static func rawTextDiffers(_ fields: [WikiKnowledgeAssertionText]) -> Bool {
    guard let first = fields.first else { return false }
    return fields.dropFirst().contains { !first.text.utf8.elementsEqual($0.text.utf8) }
  }
}

extension WikiWorkspace {
  /// Reuses current typed records and original-source checks. No provider,
  /// source writer, approval, operation or receipt is created by comparison.
  /// Already stale records are excluded with the inventory's incomplete status;
  /// a later change during this read rejects the comparison instead of rebasing it.
  public func compareKnowledgeAssertions(conceptID: String, documentID: String? = nil,
    query: String? = nil, limit: Int = 20) async throws -> WikiKnowledgeAssertionComparison {
    try Task.checkCancellation()
    let concept = try await readKnowledgeConcept(id: conceptID)
    guard concept.concept.state == .accepted else {
      throw WikiError.unavailable("채택한 개념의 주장만 비교할 수 있습니다.")
    }
    let inventory = try await knowledgeAssertionInventory(conceptID: conceptID,
      documentID: documentID, query: query, limit: limit)
    let comparison = WikiKnowledgeAssertionComparison(conceptID: conceptID, documentID: documentID, inventory: inventory)
    try validateKnowledgeAssertions(inventory)
    guard SourceDigest.sha256(try knowledgeRead(path: concept.relativePath, maximumBytes: 256 * 1024)) == concept.revision else {
      throw WikiError.changedSource
    }
    try requireKnowledgeAccess()
    try Task.checkCancellation()
    return comparison
  }

  /// Shared publication check for read-only comparison and unified lookup.
  /// Rechecks exact records, bindings and a deduplicated batch of original locations.
  func validateKnowledgeAssertions(_ inventory: WikiKnowledgeAssertionInventory) throws {
    try requireKnowledgeAccess()
    var seen = Set<WikiKnowledgeEvidence>()
    var originals: [WikiKnowledgeEvidence] = []
    for row in inventory.records {
      try Task.checkCancellation()
      try validateKnowledgeConceptBindings(try conceptBindings(in: row.record, ids: row.assertion.conceptIDs), requireExactRevision: false)
      for evidence in row.assertion.allEvidence where seen.insert(evidence).inserted { originals.append(evidence) }
    }
    // The existing reader validates each source/page once per batch. Its public
    // 1,000-reference bound is retained even when callers request more records.
    for offset in stride(from: 0, to: originals.count, by: 1000) {
      _ = try readKnowledgeEvidence(Array(originals[offset..<min(offset + 1000, originals.count)]))
    }
    for row in inventory.records {
      guard SourceDigest.sha256(try knowledgeRead(path: row.relativePath, maximumBytes: 256 * 1024)) == row.revision else {
        throw WikiError.changedSource
      }
    }
    try requireKnowledgeAccess()
    try Task.checkCancellation()
  }
}

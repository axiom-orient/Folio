import FolioOntology
import Foundation
import FolioKnowledge

/// Accepted knowledge about a single meaning. Stored quotations remain subject
/// to readKnowledgeEvidence. Only derived results have checked inference premises.
public struct WikiKnowledgeContext: Sendable {
  public struct Inference: Sendable {
    public let predicate: PredicateDefinition
    public let object: WikiKnowledgeConcept
    public let premises: [WikiKnowledgeAssertion]
  }

  /// The subject belongs to the requested category. Premises retain their original direction.
  public struct Member: Sendable {
    public let subject: WikiKnowledgeConcept
    public let predicate: PredicateDefinition
    public let premises: [WikiKnowledgeAssertion]
    public let direct: Bool
  }

  public let choices: [WikiKnowledgeConceptChoice]
  public let concept: WikiKnowledgeConcept?
  /// Accepted direct history, including previous editions and records needing review.
  public let claims: [WikiKnowledgeAssertion]
  /// Current within this read. An unquoted thought remains an interpretation, never a quotation.
  public var currentClaims: [WikiKnowledgeAssertion] {
    guard let inventory else { return [] }
    let states = inventory.assertionReviewStates
    return claims.filter { states[$0.id]?.usable == true }
  }
  public let relations: [WikiKnowledgeAssertion]
  public let inferences: [Inference]
  public let classification: [Member]
  /// Both sides passed evidence and endpoint checks during this read.
  /// Retained relations that need review are identified by inventory.recordCurrentness.
  public let conflicts: [Conflict<WikiKnowledgeAssertion>]
  public let complete: Bool
  public let diagnostics: [String]
  public let atomicSnapshot = false
  /// Resolve endpoint IDs, predicate definitions and evidence status from the same read.
  public let inventory: WikiKnowledgeGraphInventory?
}

extension WikiWorkspace {
  /// Exact preferred name or alias, including personal concepts with no original.
  /// An incomplete or ambiguous name match never selects a meaning on its own.
  public func knowledgeContext(_ name: String, conceptID: String? = nil) async throws -> WikiKnowledgeContext {
    let key = ConceptLabel.key(name)
    guard !key.isEmpty, name.utf8.count <= 512, !name.contains("\0") else {
      throw WikiError.invalidSource("개념 이름이나 별칭을 입력해 주세요.")
    }
    let index = try await knowledgeConceptInventory(matching: key, conceptID: conceptID)
    try Task.checkCancellation()
    let matches = index.records
    let choices = matches.map { record in
      WikiKnowledgeConceptChoice(id: record.concept.id, name: record.concept.labels[0].preferred,
        domain: record.concept.domain, sourceTitle: record.concept.mentions.first?.evidence.source.title ?? "")
    }
    let complete = index.coverageComplete && index.diagnostics.isEmpty
    let selected: WikiKnowledgeConceptRecord
    if let conceptID {
      guard let match = matches.first(where: { $0.concept.id == conceptID }) else { throw WikiError.changedSource }
      selected = match
    } else if complete, matches.count == 1, let match = matches.first {
      selected = match
    } else {
      return .init(choices: choices, concept: nil, claims: [], relations: [], inferences: [],
        classification: [], conflicts: [], complete: complete, diagnostics: index.diagnostics, inventory: nil)
    }

    let node = RecordReference(kind: .concept, recordID: selected.concept.id)
    let context = try await knowledgeRelations(node: node, maximumDepth: 16, scope: .init(),
      snapshotRevision: index.snapshotRevision, includeClassification: true)
    let inventory = context.inventory
    let concepts = Dictionary(uniqueKeysWithValues: inventory.concepts.map { ($0.concept.id, $0) })
    guard concepts[node.recordID]?.revision == selected.revision else { throw WikiError.changedSource }
    let assertions = Dictionary(uniqueKeysWithValues: inventory.assertions.map { ($0.assertion.id, $0) })
    let predicates = Dictionary(uniqueKeysWithValues: inventory.predicates.map { ($0.id, $0) })
    func explain(_ relation: Conclusion) throws -> (PredicateDefinition, [WikiKnowledgeAssertion]) {
      guard let predicate = predicates[relation.predicateID] else { throw WikiError.changedSource }
      let premises = try relation.proof.map { step in
        guard let record = assertions[step.assertionID], record.revision == step.revision else { throw WikiError.changedSource }
        return record.assertion
      }
      return (predicate, premises)
    }
    let inferences = try context.result.relations.filter { !$0.direct }.map { relation -> WikiKnowledgeContext.Inference in
      guard let object = concepts[relation.object.recordID] else { throw WikiError.changedSource }
      let (predicate, premises) = try explain(relation)
      return .init(predicate: predicate, object: object.concept, premises: premises)
    }
    let members = try context.classification.relations.map { relation -> WikiKnowledgeContext.Member in
      guard let subject = concepts[relation.subject.recordID] else { throw WikiError.changedSource }
      let (predicate, premises) = try explain(relation)
      return .init(subject: subject.concept, predicate: predicate, premises: premises, direct: relation.direct)
    }
    let diagnostics = index.diagnostics + inventory.diagnostics + context.classification.diagnostics
      + context.result.diagnostics + context.validation.issues.map(\.message)
    return .init(choices: choices, concept: selected.concept, claims: inventory.claims(about: node).map(\.assertion),
      relations: inventory.directRelations(involving: node).map(\.assertion), inferences: inferences,
      classification: members, conflicts: inventory.conflicts(involving: node),
      complete: complete && context.complete && context.validation.valid, diagnostics: Array(Set(diagnostics)).sorted(),
      inventory: inventory)
  }
}

extension WikiKnowledgeGraphInventory {
  package func directRelations(involving node: RecordReference) -> [WikiKnowledgeAssertionRecord] {
    assertions.filter { record in
      guard record.assertion.state == .accepted,
        case .binary(let subject, _, let object) = record.assertion.form else { return false }
      return subject == node || object.node == node
    }
  }

  package func claims(about node: RecordReference) -> [WikiKnowledgeAssertionRecord] {
    assertions.filter { record in
      let claim = record.assertion
      guard claim.state == .accepted else { return false }
      if case .binary(let subject, _, let object) = claim.form, subject == node || object.node == node { return false }
      return (node.kind == .concept && claim.conceptIDs.contains(node.recordID)) || claim.revises == node
    }
  }
}

extension WikiKnowledgeGraphInventory {
  package var disputedAssertionIDs: Set<String> {
    Set(verifiedConflicts.flatMap { ($0.affirmed + $0.negated).map(\.id) })
  }

  func conflicts(involving node: RecordReference) -> [Conflict<WikiKnowledgeAssertion>] {
    verifiedConflicts.filter { conflict in
      guard case .binary(let subject, _, let object) = conflict.affirmed.first?.form else { return false }
      return subject == node || object.node == node
    }
  }

  func conflicts(verifiedIDs: Set<String>) -> [Conflict<WikiKnowledgeAssertion>] {
    let definitions = Dictionary(uniqueKeysWithValues: predicates.map { ($0.id, $0) })
    return Conflict.detect(in: assertions.map(\.assertion)) { claim in
      guard verifiedIDs.contains(claim.id),
        case .binary(let subject, let predicateID, let object) = claim.form,
        let predicate = definitions[predicateID] else { return nil }
      return (Proposition(subject: subject, predicate: predicate, object: object,
        conditions: claim.conditions.map(\.text), value: claim.value?.text,
        unit: claim.unit?.text, edition: claim.edition?.text), claim.polarity)
    }.sorted { $0.affirmed[0].id < $1.affirmed[0].id }
  }
}

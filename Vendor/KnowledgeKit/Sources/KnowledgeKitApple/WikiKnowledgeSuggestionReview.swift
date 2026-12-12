import FolioOntology
import FolioKnowledge
import Foundation

public enum WikiKnowledgeSuggestionDecision: Sendable {
  public enum ConceptLink: Hashable, Sendable { case reference, mention, mentionAndAlias }
  case linkConcept(id: String, revision: String, as: ConceptLink = .reference)
  case createConcept(name: String, kind: ConceptKind, domain: String)
  case acceptClaim(conceptID: String, revision: String,
    polarity: AssertionPolarity? = nil, conditions: [String]? = nil)
  case acceptRelation(predicate: PredicateDefinition, endpointRevisions: [String: String],
    reversed: Bool = false, polarity: AssertionPolarity? = nil, conditions: [String]? = nil)
  case reject
}

extension WikiWorkspace {
  public func reviewKnowledgeSuggestion(_ id: String, source: WikiKnowledgeSource,
    decision: WikiKnowledgeSuggestionDecision) async throws -> WikiKnowledgeSuggestionReview {
    let lock = "knowledge-suggestion:" + source.id
    guard proposalOperations.insert(lock).inserted else { throw WikiError.conflict("같은 제안을 저장하고 있습니다.") }
    defer { proposalOperations.remove(lock) }
    var (run, previous) = try suggestionRun(source)
    guard let index = run.candidates.firstIndex(where: { $0.id == id }) else { throw WikiError.changedSource }
    let suggestion = run.candidates[index]
    if suggestion.state != .reviewable { return suggestionReview(run, source: source) }

    // Observe the original operation before considering a new write.
    if let pending = suggestion.pending {
      let status = try operationStatus(pending.operationID)
      switch status.state {
      case .committed:
        guard let receipt = status.receipt,
          receipt.relativePath == pending.relativePath else {
          throw WikiError.changedSource
        }
        run.candidates[index].recordID = pending.recordID
        run.candidates[index].pending = nil
        try storeSuggestionRun(run, source: source, previous: previous)
        return suggestionReview(run, source: source)
      case .uncertain: throw WikiError.conflict("이전 쓰기 결과를 확인해야 합니다. 같은 제안을 다시 기록하지 않았습니다.")
      case .notObserved:
        if let profileID = pending.profileOperationID, try operationStatus(profileID).state == .uncertain {
          throw WikiError.conflict("이전 관계 정의의 저장 결과를 확인해야 합니다.")
        }
      }
    }

    _ = try readKnowledgeEvidence(suggestion.evidence)
    if case .reject = decision {
      run.candidates[index].rejected = true
      run.candidates[index].pending = nil
      try storeSuggestionRun(run, source: source, previous: previous)
      return suggestionReview(run, source: source)
    }

    let operationID = UUID()
    let newID = (suggestion.pending?.isNew == true ? suggestion.pending?.recordID : nil) ?? UUID().uuidString.lowercased()
    let resultID: String
    switch decision {
    case let .createConcept(name, kind, domain):
      guard suggestion.concept != nil else { throw WikiError.changedSource }
      resultID = newID
      let record = WikiKnowledgeConcept(id: resultID, domain: domain,
        labels: [.init(language: "und", preferred: name)], mentions: [.init(evidence: suggestion.evidence)],
        nodeKind: kind, provenance: suggestion.provenance)
      let plan = try await prepareKnowledgeConcept(record, operationID: operationID)
      previous = try markSuggestionPending(&run, index: index, recordID: resultID, operationID: operationID,
        source: source, previous: previous)
      _ = try await executeKnowledgeConcept(plan, idempotencyKey: id)
    case let .linkConcept(conceptID, revision, link):
      guard let candidate = suggestion.concept else { throw WikiError.changedSource }
      resultID = conceptID
      if link == .reference {
        let current = try await readKnowledgeConcept(id: conceptID)
        guard current.revision == revision, current.concept.state == .accepted else { throw WikiError.changedSource }
        break
      }
      // Only a reviewed new location can supersede old mentions. The writer rechecks all retained evidence.
      guard let current = try await knowledgeConceptInventory(matching: nil, conceptID: conceptID).records.first,
        current.revision == revision, current.concept.state == .accepted else { throw WikiError.changedSource }
      let concept = current.concept
      let replaced = concept.supersededMentionIDs(by: suggestion.evidence.source)
      let active = concept.mentions.filter { !replaced.contains($0.evidence.id) }
      guard !concept.mentions.contains(where: { $0.isDefinition && replaced.contains($0.evidence.id) }),
        !(concept.definition?.citations.contains { replaced.contains($0.evidenceID) } ?? false) else {
        throw WikiError.conflict("이전 원문을 인용한 정의를 먼저 검토해 주세요.")
      }
      var labels = concept.labels
      if link == .mentionAndAlias, let first = labels.first, first.preferred != candidate.name, !first.aliases.contains(candidate.name) {
        labels[0] = .init(language: first.language, preferred: first.preferred, aliases: first.aliases + [candidate.name])
      }
      let alreadyLinked = active.contains { $0.evidence == suggestion.evidence }
      if alreadyLinked && labels == concept.labels && replaced.isEmpty {
        _ = try readKnowledgeEvidence(active.map(\.evidence))
      } else {
        let mention = WikiKnowledgeConceptMention(evidence: suggestion.evidence, proposalProvenance: suggestion.provenance)
        let record = WikiKnowledgeConcept(id: conceptID, domain: concept.domain, labels: labels,
          mentions: alreadyLinked ? active : active + [mention], nodeKind: concept.nodeKind,
          definition: concept.definition, provenance: concept.provenance)
        let plan = try await prepareKnowledgeRecord(.concept(record), relativePath: current.relativePath,
          expectedRevision: revision, operationID: operationID, supersededMentionIDs: replaced)
        previous = try markSuggestionPending(&run, index: index, recordID: conceptID, operationID: operationID,
          existingPath: current.relativePath, source: source, previous: previous)
        _ = try await executeKnowledgeConcept(plan, idempotencyKey: id)
      }
    case let .acceptClaim(conceptID, revision, polarity, conditions):
      guard let claim = suggestion.claim,
        let subject = run.candidates.first(where: { $0.id == claim.subject }), subject.concept != nil,
        subject.recordID == conceptID else { throw WikiError.invalidSource("주장의 개념을 먼저 확인해 주세요.") }
      resultID = newID
      let assertion = suggestion.quotedAssertion(id: resultID, conceptIDs: [conceptID], form: .text,
        polarity: polarity ?? claim.polarity, conditions: conditions ?? claim.conditions)
      let plan = try await prepareKnowledgeAssertion(assertion,
        expectedConceptRevisions: [conceptID: revision], operationID: operationID)
      previous = try markSuggestionPending(&run, index: index, recordID: resultID, operationID: operationID,
        source: source, previous: previous)
      _ = try await executeKnowledgeAssertion(plan, idempotencyKey: id)
    case let .acceptRelation(predicate, reviewedRevisions, reversed, polarity, conditions):
      guard let relation = suggestion.relation,
        let firstID = run.candidates.first(where: { $0.id == relation.subject })?.recordID,
        let secondID = run.candidates.first(where: { $0.id == relation.object })?.recordID,
        firstID != secondID else { throw WikiError.invalidSource("관계 양쪽의 개념을 먼저 확인해 주세요.") }
      let subjectID = reversed ? secondID : firstID
      let objectID = reversed ? firstID : secondID
      let subject = try await readKnowledgeConcept(id: subjectID)
      let object = try await readKnowledgeConcept(id: objectID)
      let revisions = [subjectID: subject.revision, objectID: object.revision]
      guard reviewedRevisions == revisions else { throw WikiError.changedSource }
      let schema = try knowledgeGraphSchema()
      let base = schema.profile ?? .personal
      let profile: OntologyProfile
      if let installed = base.predicate(id: predicate.id) {
        guard try installed.semanticDigest(profileID: base.profileID) == predicate.semanticDigest(profileID: base.profileID) else {
          throw WikiError.changedSource
        }
        profile = base
      } else {
        guard predicate.id.hasPrefix("urn:folio:predicate:personal:"), predicate.rule == .directOnly else {
          throw WikiError.invalidSource("사용할 관계 정의가 없습니다.")
        }
        profile = .init(predicates: base.predicates + [predicate])
      }
      resultID = newID
      let assertion = suggestion.quotedAssertion(id: resultID, conceptIDs: [subjectID, objectID],
        form: .binary(subject: .init(kind: .concept, recordID: subjectID), predicateID: predicate.id,
          object: .node(.init(kind: .concept, recordID: objectID))),
        polarity: polarity ?? relation.polarity, conditions: conditions ?? relation.conditions)
      _ = try await validateKnowledgeRelation(assertion, candidateProfile: profile,
        expectedSchemaRevision: schema.revision, expectedEndpointRevisions: revisions)
      let needsProfile = schema.profile != profile
      let profileOperationID = needsProfile ? UUID() : nil
      previous = try markSuggestionPending(&run, index: index, recordID: resultID, operationID: operationID,
        profileOperationID: profileOperationID, source: source, previous: previous)
      if let profileOperationID {
        let plan = try await prepareKnowledgeProfile(profile, expectedRevision: schema.revision, operationID: profileOperationID)
        _ = try await executeKnowledgeProfile(plan)
      }
      let review = try await knowledgeGraphReview(for: assertion)
      guard review.endpointRevisions == revisions,
        try review.predicateSemanticDigest == predicate.semanticDigest(profileID: profile.profileID) else {
        throw WikiError.changedSource
      }
      let plan = try await prepareKnowledgeRecord(.assertion(assertion), relativePath: nil, expectedRevision: nil,
        operationID: operationID, expectedConceptRevisions: revisions, graphReview: review)
      _ = try await executeKnowledgeAssertion(plan, idempotencyKey: id)
    case .reject: throw WikiError.changedSource
    }
    run.candidates[index].recordID = resultID
    run.candidates[index].pending = nil
    try storeSuggestionRun(run, source: source, previous: previous)
    return suggestionReview(run, source: source)
  }

  private func markSuggestionPending(_ run: inout WikiKnowledgeSuggestionRun, index: Int, recordID: String,
    operationID: UUID, profileOperationID: UUID? = nil, existingPath: String? = nil, source: WikiKnowledgeSource, previous: String?) throws -> String {
    run.candidates[index].pending = .init(recordID: recordID, relativePath: existingPath ?? "notes/\(recordID).md", isNew: existingPath == nil,
      operationID: operationID, profileOperationID: profileOperationID)
    return try storeSuggestionRun(run, source: source, previous: previous)
  }
}

private extension WikiKnowledgeSuggestion {
  func quotedAssertion(id: String, conceptIDs: [String], form: AssertionForm,
    polarity: AssertionPolarity, conditions: [String]) -> WikiKnowledgeAssertion {
    let citation = WikiKnowledgeAssertionCitation(evidenceID: evidence.id, quote: evidence.text)
    return .init(id: id, statement: .init(text: evidence.text, citations: [citation]), polarity: polarity,
      conceptIDs: conceptIDs, conditions: conditions.map { .init(text: $0, citations: [citation]) },
      evidence: [.init(evidence: evidence)], form: form, provenance: provenance)
  }
}

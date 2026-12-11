import FolioKnowledge
import Foundation

public enum WikiKnowledgeSuggestionDecision: Sendable {
  case linkConcept(id: String, revision: String, addAlias: Bool)
  case createConcept(name: String, kind: WikiKnowledgeNodeKind, domain: String)
  case acceptRelation(predicate: WikiKnowledgePredicateDefinition, endpointRevisions: [String: String],
    reversed: Bool = false, polarity: WikiKnowledgeAssertion.Polarity? = nil, conditions: [String]? = nil)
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
    let resultID: String
    switch decision {
    case let .createConcept(name, kind, domain):
      guard suggestion.concept != nil else { throw WikiError.changedSource }
      resultID = (suggestion.pending?.isNew == true ? suggestion.pending?.recordID : nil) ?? UUID().uuidString.lowercased()
      let record = WikiKnowledgeConcept(id: resultID, domain: domain,
        labels: [.init(language: "und", preferred: name)], mentions: [.init(evidence: suggestion.evidence)],
        nodeKind: kind, provenance: suggestion.provenance)
      let plan = try await prepareKnowledgeConcept(record, operationID: operationID)
      previous = try markSuggestionPending(&run, index: index, recordID: resultID, operationID: operationID,
        source: source, previous: previous)
      _ = try await executeKnowledgeConcept(plan, idempotencyKey: id)
    case let .linkConcept(conceptID, revision, addAlias):
      guard let candidate = suggestion.concept else { throw WikiError.changedSource }
      let current = try await readKnowledgeConcept(id: conceptID)
      let concept = current.concept
      guard current.revision == revision, concept.state == .accepted else { throw WikiError.changedSource }
      var labels = concept.labels
      if addAlias, let first = labels.first, first.preferred != candidate.name, !first.aliases.contains(candidate.name) {
        labels[0] = .init(language: first.language, preferred: first.preferred, aliases: first.aliases + [candidate.name])
      }
      let alreadyLinked = concept.mentions.contains { $0.evidence == suggestion.evidence }
      if !alreadyLinked || labels != concept.labels {
        let mention = WikiKnowledgeConceptMention(evidence: suggestion.evidence, proposalProvenance: suggestion.provenance)
        let record = WikiKnowledgeConcept(id: conceptID, domain: concept.domain, labels: labels,
          mentions: alreadyLinked ? concept.mentions : concept.mentions + [mention], nodeKind: concept.nodeKind,
          definition: concept.definition, provenance: concept.provenance)
        let plan = try await prepareKnowledgeConcept(record, relativePath: current.relativePath, expectedRevision: revision,
          operationID: operationID)
        previous = try markSuggestionPending(&run, index: index, recordID: conceptID, operationID: operationID,
          existingPath: current.relativePath, source: source, previous: previous)
        _ = try await executeKnowledgeConcept(plan, idempotencyKey: id)
      }
      resultID = conceptID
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
      let profile: WikiKnowledgeProfile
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
      resultID = (suggestion.pending?.isNew == true ? suggestion.pending?.recordID : nil) ?? UUID().uuidString.lowercased()
      let citation = WikiKnowledgeAssertionCitation(evidenceID: suggestion.evidence.id, quote: suggestion.evidence.text)
      let assertion = WikiKnowledgeAssertion(id: resultID,
        statement: .init(text: suggestion.evidence.text, citations: [citation], origin: .quoted),
        polarity: polarity ?? relation.polarity, conceptIDs: [subjectID, objectID],
        conditions: (conditions ?? relation.conditions).map { .init(text: $0, citations: [citation], origin: .quoted) },
        evidence: [.init(evidence: suggestion.evidence)],
        form: .binary(subject: .init(kind: .concept, recordID: subjectID), predicateID: predicate.id,
          object: .node(.init(kind: .concept, recordID: objectID))), provenance: suggestion.provenance)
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

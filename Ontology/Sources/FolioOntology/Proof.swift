public struct OntologyNode: Hashable, Sendable {
  public let reference: RecordReference
  public let endpointKind: EndpointKind

  public init(concept id: String, kind: ConceptKind = .concept) {
    reference = .init(kind: .concept, recordID: id)
    endpointKind = .init(kind)
  }

  public init(assertion id: String) {
    reference = .init(kind: .assertion, recordID: id)
    endpointKind = .assertion
  }
}

public struct RelationPremise: Hashable, Sendable {
  public let assertionID: String
  public let revision: String
  public let subject: RecordReference
  public let predicateID: String
  public let object: RelationObject
  public let predicateSemanticDigest: String
  /// Only current, unqualified, reviewed premises have a polarity for inference.
  public let polarity: AssertionPolarity
  public init(assertionID: String, revision: String, subject: RecordReference, predicateID: String,
    object: RelationObject, predicateSemanticDigest: String, polarity: AssertionPolarity) {
    self.assertionID = assertionID; self.revision = revision; self.subject = subject; self.predicateID = predicateID
    self.object = object; self.predicateSemanticDigest = predicateSemanticDigest
    self.polarity = polarity
  }
}

public struct ProofStep: Hashable, Sendable {
  public let assertionID: String
  public let revision: String
  public let subject: RecordReference
  public let predicateID: String
  public let object: RecordReference
  public let reversed: Bool
  public init(assertionID: String, revision: String, subject: RecordReference, predicateID: String,
    object: RecordReference, reversed: Bool = false) {
    self.assertionID = assertionID; self.revision = revision; self.subject = subject
    self.predicateID = predicateID; self.object = object; self.reversed = reversed
  }
}

public struct ProofPath: Hashable, Sendable {
  public let steps: [ProofStep]
  public var nodes: [RecordReference] { steps.first.map { [$0.subject] + steps.map(\.object) } ?? [] }
  public var derived: Bool { steps.count > 1 || steps.contains(where: \.reversed) }
  public init(steps: [ProofStep]) { self.steps = steps }
}

public struct Conclusion: Hashable, Sendable {
  public let subject: RecordReference
  public let predicateID: String
  public let object: RecordReference
  public let direct: Bool
  public let proof: [ProofStep]
  public init(subject: RecordReference, predicateID: String, object: RecordReference,
    direct: Bool, proof: [ProofStep]) {
    self.subject = subject; self.predicateID = predicateID; self.object = object; self.direct = direct; self.proof = proof
  }
}

public struct OntologyIssue: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    case duplicateIdentity, invalidIdentity, missingEndpoint, invalidEndpointKind, unsupportedPredicate
    case changedMeaning, contradiction, hierarchyCycle, relatedHierarchyConflict, budgetExceeded
  }
  public let kind: Kind
  public let assertionIDs: [String]
  public let message: String
  public init(kind: Kind, assertionIDs: [String] = [], message: String) {
    self.kind = kind; self.assertionIDs = assertionIDs; self.message = message
  }
}

public struct OntologyValidation: Sendable {
  public let issues: [OntologyIssue]
  public let complete: Bool
  public let truncated: Bool
  public let work: Int
  public var valid: Bool { complete && issues.isEmpty }
  public init(issues: [OntologyIssue], complete: Bool, truncated: Bool, work: Int) {
    self.issues = issues; self.complete = complete; self.truncated = truncated; self.work = work
  }
}

public struct PathResult: Sendable {
  public let paths: [ProofPath]
  public let complete: Bool
  public let truncated: Bool
  public let work: Int
  public let diagnostics: [String]
  public init(paths: [ProofPath], complete: Bool, truncated: Bool, work: Int, diagnostics: [String]) {
    self.paths = paths; self.complete = complete; self.truncated = truncated; self.work = work; self.diagnostics = diagnostics
  }
}

public struct RelationResult: Sendable {
  public let relations: [Conclusion]
  public let complete: Bool
  public let truncated: Bool
  public let work: Int
  public let diagnostics: [String]
  public init(relations: [Conclusion], complete: Bool, truncated: Bool, work: Int, diagnostics: [String]) {
    self.relations = relations; self.complete = complete; self.truncated = truncated; self.work = work; self.diagnostics = diagnostics
  }
}

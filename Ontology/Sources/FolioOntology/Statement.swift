public enum AssertionPolarity: String, Codable, Hashable, Sendable {
  case unspecified, affirmed, negated
}

/// A proposition keeps its scope. Text alone does not identify a contradiction.
public struct Proposition: Hashable, Sendable {
  public let subject: RecordReference
  public let predicateID: String
  public let object: RelationObject
  public let conditions: [String]
  public let value: String?
  public let unit: String?
  public let edition: String?

  public init(subject: RecordReference, predicate: PredicateDefinition, object: RelationObject,
    conditions: [String] = [], value: String? = nil, unit: String? = nil, edition: String? = nil) {
    if predicate.rule == .symmetric, let other = object.node, other.id < subject.id {
      self.subject = other
      self.object = .node(subject)
    } else {
      self.subject = subject
      self.object = object
    }
    self.predicateID = predicate.id
    self.conditions = Array(Set(conditions)).sorted()
    self.value = value
    self.unit = unit
    self.edition = edition
  }
}

/// Retain both sides and their evidence. The caller selects current, reviewed records.
public struct Conflict<Claim: Sendable>: Sendable {
  public let affirmed: [Claim]
  public let negated: [Claim]

  public static func detect(in claims: [Claim],
    describe: (Claim) -> (Proposition, AssertionPolarity)?) -> [Self] {
    var groups: [Proposition: (affirmed: [Claim], negated: [Claim])] = [:]
    for claim in claims {
      guard let (key, polarity) = describe(claim) else { continue }
      switch polarity {
      case .affirmed: groups[key, default: ([], [])].affirmed.append(claim)
      case .negated: groups[key, default: ([], [])].negated.append(claim)
      case .unspecified: continue
      }
    }
    return groups.values.compactMap { group in
      guard !group.affirmed.isEmpty, !group.negated.isEmpty else { return nil }
      return Self(affirmed: group.affirmed, negated: group.negated)
    }
  }
}

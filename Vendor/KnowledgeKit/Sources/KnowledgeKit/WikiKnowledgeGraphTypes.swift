import Foundation
import Yams

/// A concept record's semantic role. Record identity is independent of its label.
public enum WikiKnowledgeNodeKind: String, Codable, CaseIterable, Hashable, Sendable {
  case concept, `class`, individual
}

public struct WikiKnowledgeProvenance: Codable, Hashable, Sendable {
  public enum Origin: String, Codable, CaseIterable, Hashable, Sendable {
    case sourceSelection, userAuthored, modelProposal, automation, unspecified
  }
  public let origin: Origin
  public let providerID: String?
  public let inputDigest: String?
  public var isPersonal: Bool { origin == .userAuthored }

  public init(origin: Origin, providerID: String? = nil, inputDigest: String? = nil) {
    self.origin = origin; self.providerID = providerID; self.inputDigest = inputDigest
  }

  public func validated() throws -> Self {
    if origin == .modelProposal || origin == .automation, providerID == nil || inputDigest == nil {
      throw WikiError.invalidSource("Model and automation records must preserve their producer and input digest.")
    }
    if origin == .userAuthored, providerID != nil || inputDigest != nil {
      throw WikiError.invalidSource("Model provenance cannot be relabelled as user-authored knowledge.")
    }
    if let providerID {
      guard !providerID.isEmpty, providerID.utf8.count <= 512,
        !providerID.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
        throw WikiError.invalidSource("Invalid knowledge provider identity.")
      }
    }
    if let inputDigest, !Self.isDigest(inputDigest) {
      throw WikiError.invalidSource("Invalid knowledge provenance digest.")
    }
    return self
  }

  static func isDigest(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }
}

public struct WikiKnowledgeNodeReference: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: String, Codable, CaseIterable, Hashable, Sendable { case concept, assertion }
  public let kind: Kind
  public let recordID: String
  public var id: String { kind.rawValue + ":" + recordID }

  public init(kind: Kind, recordID: String) { self.kind = kind; self.recordID = recordID }

  public func validated() throws -> Self {
    try Self.validateIdentity(recordID)
    return self
  }

  package static func validateIdentity(_ value: String) throws {
    guard !value.isEmpty, value.utf8.count <= 512,
      value == value.precomposedStringWithCanonicalMapping,
      value == value.trimmingCharacters(in: .whitespacesAndNewlines),
      !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
      !value.contains("/"), !value.contains("\\"), value != ".", value != ".." else {
      throw WikiError.invalidSource("Invalid knowledge record identity.")
    }
  }
}

/// Rebuildable candidate hints, never evidence or permission to use a premise.
/// Kept with parsed document metadata so unrelated files do not consume a
/// selected node's record-reading budget.
package struct WikiKnowledgeRecordIndex: Codable, Hashable, Sendable {
  package let role: String?
  package let form: WikiKnowledgeAssertionForm?
  package let conceptIDs: [String]
  package let revises: WikiKnowledgeNodeReference?
  package let malformed: Bool

  package static func read(from entry: Node?, documentID: String?) -> Self? {
    guard let entry else { return nil }
    do {
      guard entry.tag.rawValue == "tag:yaml.org,2002:str", let text = entry.scalar?.string,
        let fields = try WikiJSONValue.parse(Data(text.utf8)).objectValue else { throw WikiError.changedSource }
      let record = try WikiOntologyRecord(fields: fields)
      guard record.recordID == documentID, [1, 2].contains(record.schemaVersion),
        ["concept", "assertion", "ocrMigration"].contains(record.role) else { throw WikiError.changedSource }
      let decoder = JSONDecoder()
      let form = try fields["form"].flatMap { try decoder.decode(WikiKnowledgeAssertionForm?.self, from: $0.encoded()) }
      let revises = try fields["revises"].flatMap { try decoder.decode(WikiKnowledgeNodeReference?.self, from: $0.encoded())?.validated() }
      let ids = try fields["conceptIDs"].map { try decoder.decode([String].self, from: $0.encoded()) } ?? []
      guard ids.count <= 256 else { throw WikiError.changedSource }
      for id in ids { try WikiKnowledgeNodeReference.validateIdentity(id) }
      if case .binary(let subject, _, let object)? = form {
        _ = try subject.validated()
        if let node = object.node { _ = try node.validated() }
      }
      return .init(role: record.role, form: form, conceptIDs: ids, revises: revises, malformed: false)
    } catch {
      // A damaged or future record remains a visible coverage limitation.
      return .init(role: nil, form: nil, conceptIDs: [], revises: nil, malformed: true)
    }
  }
}

public enum WikiKnowledgeRelationObject: Hashable, Sendable, Codable {
  case node(WikiKnowledgeNodeReference)
  case valueField

  public var node: WikiKnowledgeNodeReference? { if case .node(let value) = self { value } else { nil } }
  private enum CodingKeys: String, CodingKey { case kind, node }
  private enum Kind: String, Codable { case node, valueField }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(Kind.self, forKey: .kind) {
    case .node: self = .node(try container.decode(WikiKnowledgeNodeReference.self, forKey: .node))
    case .valueField:
      guard !container.contains(.node) else {
        throw DecodingError.dataCorruptedError(forKey: .node, in: container, debugDescription: "A valueField has no node.")
      }
      self = .valueField
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .node(let reference):
      try container.encode(Kind.node, forKey: .kind); try container.encode(reference, forKey: .node)
    case .valueField: try container.encode(Kind.valueField, forKey: .kind)
    }
  }
}

public enum WikiKnowledgeAssertionForm: Hashable, Sendable, Codable {
  case text
  case binary(subject: WikiKnowledgeNodeReference, predicateID: String, object: WikiKnowledgeRelationObject)

  private enum CodingKeys: String, CodingKey { case kind, subject, predicateID, object }
  private enum Kind: String, Codable { case text, binary }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(Kind.self, forKey: .kind) {
    case .text:
      guard !container.contains(.subject), !container.contains(.predicateID), !container.contains(.object) else {
        throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Text form has no binary fields.")
      }
      self = .text
    case .binary:
      self = .binary(subject: try container.decode(WikiKnowledgeNodeReference.self, forKey: .subject),
        predicateID: try container.decode(String.self, forKey: .predicateID),
        object: try container.decode(WikiKnowledgeRelationObject.self, forKey: .object))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .text: try container.encode(Kind.text, forKey: .kind)
    case .binary(let subject, let predicateID, let object):
      try container.encode(Kind.binary, forKey: .kind)
      try container.encode(subject, forKey: .subject); try container.encode(predicateID, forKey: .predicateID)
      try container.encode(object, forKey: .object)
    }
  }

  public func validated() throws -> Self {
    if case .binary(let subject, let predicateID, let object) = self {
      _ = try subject.validated(); try WikiKnowledgePredicateDefinition.validateID(predicateID)
      if let node = object.node { _ = try node.validated() }
    }
    return self
  }
}

public enum WikiKnowledgeEndpointKind: String, Codable, CaseIterable, Hashable, Sendable {
  case concept, `class`, individual, assertion, valueField
  public init(_ kind: WikiKnowledgeNodeKind) {
    switch kind { case .concept: self = .concept; case .class: self = .class; case .individual: self = .individual }
  }
}

/// Only these fixed rules execute. A custom predicate is always directOnly.
public enum WikiKnowledgeRule: String, Codable, CaseIterable, Hashable, Sendable {
  case directOnly, symmetric, broaderReachable, subclassReachable, instanceInheritance
}

public struct WikiKnowledgePredicateDefinition: Codable, Hashable, Sendable, Identifiable {
  public let id: String
  public let label: String
  public let aliases: [String]
  public let definition: String
  public let subjectKinds: [WikiKnowledgeEndpointKind]
  public let objectKinds: [WikiKnowledgeEndpointKind]
  public let rule: WikiKnowledgeRule

  public init(id: String, label: String, aliases: [String] = [], definition: String,
    subjectKinds: [WikiKnowledgeEndpointKind], objectKinds: [WikiKnowledgeEndpointKind],
    rule: WikiKnowledgeRule = .directOnly) {
    self.id = id; self.label = label; self.aliases = aliases; self.definition = definition
    self.subjectKinds = subjectKinds; self.objectKinds = objectKinds; self.rule = rule
  }

  private enum CodingKeys: String, CodingKey { case id, label, aliases, definition, subjectKinds, objectKinds, rule }
  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id); label = try c.decode(String.self, forKey: .label)
    aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
    definition = try c.decode(String.self, forKey: .definition)
    subjectKinds = try c.decode([WikiKnowledgeEndpointKind].self, forKey: .subjectKinds)
    objectKinds = try c.decode([WikiKnowledgeEndpointKind].self, forKey: .objectKinds)
    rule = try c.decode(WikiKnowledgeRule.self, forKey: .rule)
  }

  public func allows(subject: WikiKnowledgeEndpointKind, object: WikiKnowledgeEndpointKind) -> Bool {
    subjectKinds.contains(subject) && objectKinds.contains(object)
  }

  public func semanticDigest(profileID: String, schemaVersion: Int = 1) throws -> String {
    struct Meaning: Encodable {
      let profileID: String; let schemaVersion: Int; let id: String; let definition: String
      let direction: String; let subjectKinds: [String]; let objectKinds: [String]; let rule: WikiKnowledgeRule
    }
    let value = Meaning(profileID: profileID, schemaVersion: schemaVersion, id: id, definition: definition,
      direction: rule == .symmetric ? "symmetric" : "directed",
      subjectKinds: subjectKinds.map(\.rawValue).sorted(), objectKinds: objectKinds.map(\.rawValue).sorted(), rule: rule)
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    return SourceDigest.sha256(try encoder.encode(value))
  }

  public func validated() throws -> Self {
    try Self.validateID(id)
    guard Self.validText(label, maximum: 512), Self.validText(definition, maximum: 4096),
      aliases.count <= 32, aliases.allSatisfy({ Self.validText($0, maximum: 512) }), Set(aliases).count == aliases.count,
      !subjectKinds.isEmpty, !objectKinds.isEmpty, !subjectKinds.contains(.valueField),
      Set(subjectKinds).count == subjectKinds.count, Set(objectKinds).count == objectKinds.count else {
      throw WikiError.invalidSource("Invalid knowledge predicate definition.")
    }
    return self
  }

  package static func validateID(_ id: String) throws {
    guard validText(id, maximum: 512), id == id.precomposedStringWithCanonicalMapping,
      id.hasPrefix("urn:"), !id.contains(where: \.isWhitespace) else {
      throw WikiError.invalidSource("Knowledge predicate IDs must be stable URNs.")
    }
  }

  private static func validText(_ text: String, maximum: Int) -> Bool {
    !text.isEmpty && text.utf8.count <= maximum && text == text.trimmingCharacters(in: .whitespacesAndNewlines)
      && !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
  }
}

public struct WikiKnowledgeProfile: Codable, Hashable, Sendable {
  public static let personalID = "folio.personal.v1"
  public let schemaVersion: Int
  public let profileID: String
  public let predicates: [WikiKnowledgePredicateDefinition]

  public init(schemaVersion: Int = 1, profileID: String = Self.personalID,
    predicates: [WikiKnowledgePredicateDefinition]) {
    self.schemaVersion = schemaVersion; self.profileID = profileID; self.predicates = predicates
  }

  public func predicate(id: String) -> WikiKnowledgePredicateDefinition? { predicates.first { $0.id == id } }

  public var semanticDigest: String {
    get throws {
      let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
      let meanings = try predicates.sorted { $0.id < $1.id }.map { try $0.semanticDigest(profileID: profileID, schemaVersion: schemaVersion) }
      return SourceDigest.sha256(try encoder.encode([String(schemaVersion), profileID] + meanings))
    }
  }

  public func validated() throws -> Self {
    guard schemaVersion == 1, profileID == Self.personalID, predicates.count <= 128,
      Set(predicates.map(\.id)).count == predicates.count else {
      throw WikiError.invalidSource("Unsupported knowledge profile or duplicate predicate identity.")
    }
    for predicate in predicates {
      _ = try predicate.validated()
      if let reserved = Self.personal.predicate(id: predicate.id) {
        guard try reserved.semanticDigest(profileID: profileID) == predicate.semanticDigest(profileID: profileID) else {
          throw WikiError.invalidSource("A reserved knowledge predicate has an unsupported meaning: \(predicate.id)")
        }
      } else {
        guard predicate.rule == .directOnly else {
          throw WikiError.invalidSource("Custom predicates must use the directOnly rule.")
        }
      }
    }
    return self
  }

  /// A template only. The existing source writer owns edits and approval.
  public func frontmatterSection() throws -> String {
    _ = try validated()
    let encoded = try YAMLEncoder().encode(self)
    return "knowledge:\n" + encoded.split(separator: "\n", omittingEmptySubsequences: false)
      .filter { !$0.isEmpty }.map { "  " + $0 }.joined(separator: "\n") + "\n"
  }

  public static let personal = Self(predicates: [
    .init(id: "urn:folio:predicate:broader", label: "상위 개념", definition: "주어보다 넓은 개념을 목적어로 연결한다.",
      subjectKinds: [.concept], objectKinds: [.concept], rule: .broaderReachable),
    .init(id: "urn:folio:predicate:related", label: "관련 개념", definition: "서로 연관된 개념을 연결한다.",
      subjectKinds: [.concept], objectKinds: [.concept], rule: .symmetric),
    .init(id: "urn:folio:predicate:subclassOf", label: "상위 분류", definition: "주어 분류보다 넓은 상위 분류를 목적어로 연결한다.",
      subjectKinds: [.class], objectKinds: [.class], rule: .subclassReachable),
    .init(id: "urn:folio:predicate:instanceOf", label: "사례 분류", definition: "주어 개별 대상을 목적어 분류의 사례로 연결한다.",
      subjectKinds: [.individual], objectKinds: [.class], rule: .instanceInheritance),
    .init(id: "urn:folio:predicate:supports", label: "지지한다", definition: "사용자가 주어 주장을 목적어 주장의 지지로 연결한다.",
      subjectKinds: [.assertion], objectKinds: [.assertion]),
    .init(id: "urn:folio:predicate:challenges", label: "문제를 제기한다", definition: "사용자가 주어 주장을 목적어 주장에 대한 문제 제기로 연결한다.",
      subjectKinds: [.assertion], objectKinds: [.assertion]),
  ])
}

public struct WikiKnowledgeGraphVertex: Hashable, Sendable {
  public let reference: WikiKnowledgeNodeReference
  public let nodeKind: WikiKnowledgeNodeKind?
  public let revision: String
  public init(reference: WikiKnowledgeNodeReference, nodeKind: WikiKnowledgeNodeKind?, revision: String) {
    self.reference = reference; self.nodeKind = nodeKind; self.revision = revision
  }
  public var endpointKind: WikiKnowledgeEndpointKind? {
    if reference.kind == .assertion { return nodeKind == nil ? .assertion : nil }
    return nodeKind.map(WikiKnowledgeEndpointKind.init)
  }
}

public struct WikiKnowledgeGraphEdge: Hashable, Sendable {
  public let assertionID: String
  public let revision: String
  public let subject: WikiKnowledgeNodeReference
  public let predicateID: String
  public let object: WikiKnowledgeRelationObject
  public let predicateSemanticDigest: String
  /// The caller checks acceptance, positive polarity, no qualifiers and current dependencies/evidence.
  public let eligibleForInference: Bool
  public init(assertionID: String, revision: String, subject: WikiKnowledgeNodeReference, predicateID: String,
    object: WikiKnowledgeRelationObject, predicateSemanticDigest: String, eligibleForInference: Bool) {
    self.assertionID = assertionID; self.revision = revision; self.subject = subject; self.predicateID = predicateID
    self.object = object; self.predicateSemanticDigest = predicateSemanticDigest; self.eligibleForInference = eligibleForInference
  }
}

public struct WikiKnowledgeGraphStep: Hashable, Sendable {
  public let assertionID: String
  public let revision: String
  public let subject: WikiKnowledgeNodeReference
  public let predicateID: String
  public let object: WikiKnowledgeNodeReference
  public let reversed: Bool
  public init(assertionID: String, revision: String, subject: WikiKnowledgeNodeReference, predicateID: String,
    object: WikiKnowledgeNodeReference, reversed: Bool = false) {
    self.assertionID = assertionID; self.revision = revision; self.subject = subject
    self.predicateID = predicateID; self.object = object; self.reversed = reversed
  }
}

public struct WikiKnowledgeGraphPath: Hashable, Sendable {
  public let steps: [WikiKnowledgeGraphStep]
  public var nodes: [WikiKnowledgeNodeReference] { steps.first.map { [$0.subject] + steps.map(\.object) } ?? [] }
  public var derived: Bool { steps.count > 1 || steps.contains(where: \.reversed) }
  public init(steps: [WikiKnowledgeGraphStep]) { self.steps = steps }
}

public struct WikiKnowledgeGraphRelation: Hashable, Sendable {
  public let subject: WikiKnowledgeNodeReference
  public let predicateID: String
  public let object: WikiKnowledgeNodeReference
  public let direct: Bool
  public let proof: [WikiKnowledgeGraphStep]
  public init(subject: WikiKnowledgeNodeReference, predicateID: String, object: WikiKnowledgeNodeReference,
    direct: Bool, proof: [WikiKnowledgeGraphStep]) {
    self.subject = subject; self.predicateID = predicateID; self.object = object; self.direct = direct; self.proof = proof
  }
}

public struct WikiKnowledgeGraphIssue: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    case duplicateIdentity, invalidIdentity, missingEndpoint, invalidEndpointKind, unsupportedPredicate
    case changedMeaning, hierarchyCycle, relatedHierarchyConflict, budgetExceeded
  }
  public let kind: Kind
  public let assertionIDs: [String]
  public let message: String
  public init(kind: Kind, assertionIDs: [String] = [], message: String) {
    self.kind = kind; self.assertionIDs = assertionIDs; self.message = message
  }
}

public struct WikiKnowledgeGraphValidation: Sendable {
  public let issues: [WikiKnowledgeGraphIssue]
  public let complete: Bool
  public let truncated: Bool
  public let work: Int
  public var valid: Bool { complete && issues.isEmpty }
  public init(issues: [WikiKnowledgeGraphIssue], complete: Bool, truncated: Bool, work: Int) {
    self.issues = issues; self.complete = complete; self.truncated = truncated; self.work = work
  }
}

public struct WikiKnowledgeGraphPathResult: Sendable {
  public let paths: [WikiKnowledgeGraphPath]
  public let complete: Bool
  public let truncated: Bool
  public let work: Int
  public let diagnostics: [String]
  public init(paths: [WikiKnowledgeGraphPath], complete: Bool, truncated: Bool, work: Int, diagnostics: [String]) {
    self.paths = paths; self.complete = complete; self.truncated = truncated; self.work = work; self.diagnostics = diagnostics
  }
}

public struct WikiKnowledgeGraphRelationResult: Sendable {
  public let relations: [WikiKnowledgeGraphRelation]
  public let complete: Bool
  public let truncated: Bool
  public let work: Int
  public let diagnostics: [String]
  public init(relations: [WikiKnowledgeGraphRelation], complete: Bool, truncated: Bool, work: Int, diagnostics: [String]) {
    self.relations = relations; self.complete = complete; self.truncated = truncated; self.work = work; self.diagnostics = diagnostics
  }
}

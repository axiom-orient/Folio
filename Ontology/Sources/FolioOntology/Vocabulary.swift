import Foundation
import CryptoKit

public struct OntologyError: LocalizedError, Sendable {
  public let message: String
  public var errorDescription: String? { message }
  init(_ message: String) { self.message = message }
}

private func digest<T: Encodable>(_ value: T) throws -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys]
  return SHA256.hash(data: try encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
}

public struct ConceptLabel: Codable, Hashable, Sendable {
  public let language: String
  public let preferred: String
  public let aliases: [String]
  public init(language: String, preferred: String, aliases: [String] = []) {
    self.language = language; self.preferred = preferred; self.aliases = aliases
  }
  private enum CodingKeys: String, CodingKey { case language, preferred, aliases }
  public init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    language = try fields.decode(String.self, forKey: .language)
    preferred = try fields.decode(String.self, forKey: .preferred)
    aliases = try fields.decodeIfPresent([String].self, forKey: .aliases) ?? []
  }

  public static func key(_ value: String) -> String {
    value.precomposedStringWithCanonicalMapping.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  public func matches(key normalizedName: String) -> Bool {
    Self.key(preferred) == normalizedName || aliases.contains { Self.key($0) == normalizedName }
  }
}

/// A concept record's semantic role. Record identity is independent of its label.
public enum ConceptKind: String, Codable, CaseIterable, Hashable, Sendable {
  case concept, `class`, individual
}

public struct KnowledgeProvenance: Codable, Hashable, Sendable {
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
      throw OntologyError("Model and automation records must preserve their producer and input digest.")
    }
    if origin == .userAuthored, providerID != nil || inputDigest != nil {
      throw OntologyError("Model provenance cannot be relabelled as user-authored knowledge.")
    }
    if let providerID {
      guard !providerID.isEmpty, providerID.utf8.count <= 512,
        !providerID.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
        throw OntologyError("Invalid knowledge provider identity.")
      }
    }
    if let inputDigest, !Self.isDigest(inputDigest) {
      throw OntologyError("Invalid knowledge provenance digest.")
    }
    return self
  }

  static func isDigest(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }
}

public struct RecordReference: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: String, Codable, CaseIterable, Hashable, Sendable { case concept, assertion }
  public let kind: Kind
  public let recordID: String
  public var id: String { kind.rawValue + ":" + recordID }

  public init(kind: Kind, recordID: String) { self.kind = kind; self.recordID = recordID }

  public func validated() throws -> Self {
    try Self.validateIdentity(recordID)
    return self
  }

  public static func validateIdentity(_ value: String) throws {
    guard !value.isEmpty, value.utf8.count <= 512,
      value == value.precomposedStringWithCanonicalMapping,
      value == value.trimmingCharacters(in: .whitespacesAndNewlines),
      !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
      !value.contains("/"), !value.contains("\\"), value != ".", value != ".." else {
      throw OntologyError("Invalid knowledge record identity.")
    }
  }
}

public enum RelationObject: Hashable, Sendable, Codable {
  case node(RecordReference)
  case valueField

  public var node: RecordReference? { if case .node(let value) = self { value } else { nil } }
  private enum CodingKeys: String, CodingKey { case kind, node }
  private enum Kind: String, Codable { case node, valueField }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(Kind.self, forKey: .kind) {
    case .node: self = .node(try container.decode(RecordReference.self, forKey: .node))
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

public enum AssertionForm: Hashable, Sendable, Codable {
  case text
  case binary(subject: RecordReference, predicateID: String, object: RelationObject)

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
      self = .binary(subject: try container.decode(RecordReference.self, forKey: .subject),
        predicateID: try container.decode(String.self, forKey: .predicateID),
        object: try container.decode(RelationObject.self, forKey: .object))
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
      _ = try subject.validated(); try PredicateDefinition.validateID(predicateID)
      if let node = object.node { _ = try node.validated() }
    }
    return self
  }
}

public enum EndpointKind: String, Codable, CaseIterable, Hashable, Sendable {
  case concept, `class`, individual, assertion, valueField
  public init(_ kind: ConceptKind) {
    switch kind { case .concept: self = .concept; case .class: self = .class; case .individual: self = .individual }
  }
}

/// Only these fixed rules execute. A custom predicate is always directOnly.
public enum InferenceRule: String, Codable, CaseIterable, Hashable, Sendable {
  case directOnly, symmetric, broaderReachable, subclassReachable, instanceInheritance
}

public struct PredicateDefinition: Codable, Hashable, Sendable, Identifiable {
  public let id: String
  public let label: String
  public let aliases: [String]
  public let definition: String
  public let subjectKinds: [EndpointKind]
  public let objectKinds: [EndpointKind]
  public let rule: InferenceRule

  public init(id: String, label: String, aliases: [String] = [], definition: String,
    subjectKinds: [EndpointKind], objectKinds: [EndpointKind],
    rule: InferenceRule = .directOnly) {
    self.id = id; self.label = label; self.aliases = aliases; self.definition = definition
    self.subjectKinds = subjectKinds; self.objectKinds = objectKinds; self.rule = rule
  }

  private enum CodingKeys: String, CodingKey { case id, label, aliases, definition, subjectKinds, objectKinds, rule }
  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id); label = try c.decode(String.self, forKey: .label)
    aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
    definition = try c.decode(String.self, forKey: .definition)
    subjectKinds = try c.decode([EndpointKind].self, forKey: .subjectKinds)
    objectKinds = try c.decode([EndpointKind].self, forKey: .objectKinds)
    rule = try c.decode(InferenceRule.self, forKey: .rule)
  }

  public func allows(subject: EndpointKind, object: EndpointKind) -> Bool {
    subjectKinds.contains(subject) && objectKinds.contains(object)
  }

  public func semanticDigest(profileID: String, schemaVersion: Int = 1) throws -> String {
    struct Meaning: Encodable {
      let profileID: String; let schemaVersion: Int; let id: String; let definition: String
      let direction: String; let subjectKinds: [String]; let objectKinds: [String]; let rule: InferenceRule
    }
    let value = Meaning(profileID: profileID, schemaVersion: schemaVersion, id: id, definition: definition,
      direction: rule == .symmetric ? "symmetric" : "directed",
      subjectKinds: subjectKinds.map(\.rawValue).sorted(), objectKinds: objectKinds.map(\.rawValue).sorted(), rule: rule)
    return try digest(value)
  }

  public func validated() throws -> Self {
    try Self.validateID(id)
    guard Self.validText(label, maximum: 512), Self.validText(definition, maximum: 4096),
      aliases.count <= 32, aliases.allSatisfy({ Self.validText($0, maximum: 512) }), Set(aliases).count == aliases.count,
      !subjectKinds.isEmpty, !objectKinds.isEmpty, !subjectKinds.contains(.valueField),
      Set(subjectKinds).count == subjectKinds.count, Set(objectKinds).count == objectKinds.count else {
      throw OntologyError("Invalid knowledge predicate definition.")
    }
    return self
  }

  public static func validateID(_ id: String) throws {
    guard validText(id, maximum: 512), id == id.precomposedStringWithCanonicalMapping,
      id.hasPrefix("urn:"), !id.contains(where: \.isWhitespace) else {
      throw OntologyError("Knowledge predicate IDs must be stable URNs.")
    }
  }

  private static func validText(_ text: String, maximum: Int) -> Bool {
    !text.isEmpty && text.utf8.count <= maximum && text == text.trimmingCharacters(in: .whitespacesAndNewlines)
      && !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
  }
}

public struct OntologyProfile: Codable, Hashable, Sendable {
  public static let personalID = "folio.personal.v1"
  public let schemaVersion: Int
  public let profileID: String
  public let predicates: [PredicateDefinition]

  public init(schemaVersion: Int = 1, profileID: String = Self.personalID,
    predicates: [PredicateDefinition]) {
    self.schemaVersion = schemaVersion; self.profileID = profileID; self.predicates = predicates
  }

  public func predicate(id: String) -> PredicateDefinition? { predicates.first { $0.id == id } }

  public var semanticDigest: String {
    get throws {
      let meanings = try predicates.sorted { $0.id < $1.id }.map { try $0.semanticDigest(profileID: profileID, schemaVersion: schemaVersion) }
      return try digest([String(schemaVersion), profileID] + meanings)
    }
  }

  public func validated() throws -> Self {
    guard schemaVersion == 1, profileID == Self.personalID, predicates.count <= 128,
      Set(predicates.map(\.id)).count == predicates.count else {
      throw OntologyError("Unsupported knowledge profile or duplicate predicate identity.")
    }
    for predicate in predicates {
      _ = try predicate.validated()
      if let reserved = Self.personal.predicate(id: predicate.id) {
        guard try reserved.semanticDigest(profileID: profileID) == predicate.semanticDigest(profileID: profileID) else {
          throw OntologyError("A reserved knowledge predicate has an unsupported meaning: \(predicate.id)")
        }
      } else {
        guard predicate.rule == .directOnly else {
          throw OntologyError("Custom predicates must use the directOnly rule.")
        }
      }
    }
    return self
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

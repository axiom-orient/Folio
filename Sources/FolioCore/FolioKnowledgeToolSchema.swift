import FolioOntology
import Foundation
import FolioKnowledge
import FolioKnowledgeApple

public enum FolioKnowledgeToolAccess: Sendable { case readOnly, readWrite }

public struct FolioKnowledgeToolDescriptor: Sendable {
  public let name: String
  public let description: String
  public let inputSchemaJSON: String
  public let outputSchemaJSON: String
  public let readOnly: Bool
  public let destructive: Bool

  public init(name: String, description: String, inputSchemaJSON: String,
    outputSchemaJSON: String? = nil, readOnly: Bool = true, destructive: Bool = false
  ) {
    self.name = name; self.description = description; self.inputSchemaJSON = inputSchemaJSON
    self.outputSchemaJSON = outputSchemaJSON ?? FolioCommandResponse.schemaJSON(for: name)
    self.readOnly = readOnly; self.destructive = destructive
  }
}

public struct FolioKnowledgeToolResult: Sendable {
  public let json: String
  public let isError: Bool
  public let status: FolioCommandStatus
  public let exitCode: Int32
}

struct KnowledgeToolInput {
  let fields: [String: WikiJSONValue]
  init(_ json: String, allowed: Set<String>, required: Set<String> = [], maximumBytes: Int = 65_536) throws {
    guard json.utf8.count <= maximumBytes, let fields = try WikiJSONValue.parse(Data(json.utf8), maximumBytes: maximumBytes).objectValue,
      Set(fields.keys).isSubset(of: allowed), required.isSubset(of: Set(fields.keys)) else {
      throw WikiError.invalidSource("도구의 필수 입력과 허용 필드를 확인해 주세요.")
    }
    self.fields = fields
  }
  func string(_ key: String, maximum: Int = 8_192, required: Bool = false) throws -> String? {
    guard let value = fields[key] else {
      if required { throw WikiError.invalidSource("\(key) 입력이 필요합니다.") }; return nil
    }
    guard let text = value.stringValue, text.utf8.count <= maximum, !text.contains("\0"),
      !required || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw WikiError.invalidSource("\(key) 입력을 확인해 주세요.")
    }
    return text
  }
  func reference(_ key: String, required: Bool = false) throws -> RecordReference? {
    guard let value = fields[key] else {
      if required { throw WikiError.invalidSource("\(key) 대상을 선택해 주세요.") }; return nil
    }
    guard let object = value.objectValue, Set(object.keys) == ["kind", "recordID"] else {
      throw WikiError.invalidSource("대상의 kind와 recordID가 필요합니다.")
    }
    guard let reference = try? JSONDecoder().decode(RecordReference.self, from: value.encoded()) else {
      throw WikiError.invalidSource("대상의 kind와 recordID를 확인해 주세요.")
    }
    return try reference.validated()
  }
  func strings(_ key: String, maximumCount: Int, maximumBytes: Int) throws -> [String]? {
    guard let value = fields[key] else { return nil }
    guard let items = value.arrayValue, items.count <= maximumCount else { throw WikiError.invalidSource("\(key) 목록 한도를 확인해 주세요.") }
    return try items.map {
      guard let text = $0.stringValue, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        text.utf8.count <= maximumBytes, !text.contains("\0") else { throw WikiError.invalidSource("\(key) 항목을 확인해 주세요.") }
      return text
    }
  }
  func uuid(_ key: String) throws -> UUID {
    guard let text = try string(key, maximum: 36, required: true), let id = UUID(uuidString: text) else {
      throw WikiError.invalidSource("준비 항목 ID를 확인해 주세요.")
    }
    return id
  }
  func boolean(_ key: String, default fallback: Bool = false) throws -> Bool {
    guard let field = fields[key] else { return fallback }
    guard case .bool(let value) = field else { throw WikiError.invalidSource("\(key)는 boolean이어야 합니다.") }
    return value
  }
}

enum KnowledgeToolSchema {
  static let all: [FolioKnowledgeToolDescriptor] = {
    let text: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 8192]
    let id: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 512]
    let cursor: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 16384]
    let uuid: [String: Any] = ["type": "string", "format": "uuid"]
    let ref: [String: Any] = object(["kind": ["type": "string", "enum": ["concept", "assertion"]], "recordID": id], required: ["kind", "recordID"])
    let revision: [String: Any] = ["type": "string", "pattern": "^[0-9a-f]{64}$"]
    func list(_ maximum: Int, _ length: Int) -> [String: Any] {
      ["type": "array", "maxItems": maximum, "items": ["type": "string", "minLength": 1, "maxLength": length]]
    }
    func descriptor(_ name: String, _ description: String, _ schema: [String: Any], readOnly: Bool = true, destructive: Bool = false) -> FolioKnowledgeToolDescriptor {
      let bytes = try! JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
      return .init(name: name, description: description, inputSchemaJSON: String(decoding: bytes, as: UTF8.self), readOnly: readOnly, destructive: destructive)
    }
    let target: [String: Any] = ["node": ref, "expectedRevision": revision]
    var concept = target
    concept.merge(["action": ["const": "concept"], "name": id, "definition": ["type": "string", "maxLength": 8192],
      "aliases": list(64, 512), "domain": ["type": "string", "maxLength": 256],
      "nodeKind": ["type": "string", "enum": ["concept", "class", "individual"]]]) { _, new in new }
    var thought = target
    thought.merge(["action": ["const": "thought"], "statement": text, "conceptIDs": list(32, 512)]) { _, new in new }
    var relation = target
    relation.merge(["action": ["const": "relation"], "subject": ref, "object": ref, "predicateID": id,
      "predicate": object(["label": id, "definition": text], required: ["label", "definition"]), "conditions": list(32, 2048)]) { _, new in new }
    var retire = target; retire["action"] = ["const": "retire"]
    func versions(_ properties: [String: Any], required: [String]) -> [[String: Any]] {
      var create = properties; create.removeValue(forKey: "node"); create.removeValue(forKey: "expectedRevision")
      return [object(create, required: required), object(properties, required: required + ["node", "expectedRevision"])]
    }
    var existingRelation = relation; existingRelation.removeValue(forKey: "predicate")
    var newRelation = relation; newRelation.removeValue(forKey: "predicateID")
    let preparations = versions(concept, required: ["action", "name"])
      + versions(thought, required: ["action", "statement"])
      + versions(existingRelation, required: ["action", "subject", "object", "predicateID"])
      + versions(newRelation, required: ["action", "subject", "object", "predicate"])
      + [object(retire, required: ["action", "node", "expectedRevision"]), object(["retryPlanID": uuid], required: ["retryPlanID"])]
    return [
      descriptor("folio_find", "Find saved personal knowledge by name, alias or text. Equal names never imply equal objects. Pages contain at most 20 matching nodes. Optional documentID restricts every source to that document and excludes unsourced personal records.", object(["query": ["type": "string", "maxLength": 8192], "kind": ["type": "string", "enum": ["concept", "class", "individual", "assertion"]], "cursor": ["type": "string", "maxLength": 16384], "documentID": id])),
      descriptor("folio_read", "Read a saved node, its revision and predicate definitions. Optional evidenceID opens that node's original through the strict reader. documentID retains a selected-document scope; stored quotation metadata is not verified text.", object(["node": ref, "evidenceID": id, "documentID": id], required: ["node"])),
      descriptor("folio_query", "Use name for an exact personal name or alias across the workspace. If ambiguous, repeat with conceptID from choices. Returns recorded history, relations, conflicts and proofs. Only verified and unquoted reviewState rows are active. Unquoted rows have no external citation. Use folio_read for original quotations. For document scope use node with optional documentID, plus to for a bounded path. Page with nextCursor and unchanged arguments. coverageComplete describes coverage and complete also requires the last page.", ["type": "object", "oneOf": [
        object(["name": id, "conceptID": id, "cursor": cursor], required: ["name"]),
        object(["node": ref, "cursor": cursor, "documentID": id], required: ["node"]),
        object(["node": ref, "to": ref, "documentID": id], required: ["node", "to"])
      ]]),
      descriptor("folio_prepare", "Prepare one personal concept, thought, connection or retirement without changing source. Updates and retirement require the revision from folio_read. The host supplies provenance, IDs and bindings. Empty definition removes it. Review the exact preview, then execute its planID. Retry with retryPlanID alone only after needsPreparation; the intended record ID is retained.", ["type": "object", "oneOf": preparations], readOnly: false),
      descriptor("folio_execute", "Apply only a previously prepared plan within host-granted write authority. After cancellation or a lost response use folio_operation with the same planID; never blindly prepare or replay an uncertain write. Profile and relation are separate commits.", object(["planID": uuid], required: ["planID"]), readOnly: false, destructive: true),
      descriptor("folio_operation", "Observe one existing plan/operation without executing it. Omit planID to find current pending plans. committed is a durable receipt; applied lacks a receipt; uncertain must be reconciled before retry.", object(["planID": uuid])),
      descriptor("folio_discard", "Forget only an unsubmitted or confirmed not-observed preparation. This never deletes source or undoes a profile/knowledge commit. Uncertain work remains available for observation.", object(["planID": uuid], required: ["planID"]), readOnly: false)
    ]
  }()

  private static func object(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
    ["type": "object", "additionalProperties": false, "properties": properties, "required": required]
  }
}

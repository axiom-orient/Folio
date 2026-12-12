import Foundation

@MainActor public protocol FolioCommandService: AnyObject, Sendable {
  var descriptors: [FolioKnowledgeToolDescriptor] { get }
  func call(_ name: String, argumentsJSON: String) async throws -> FolioKnowledgeToolResult
}

public enum FolioCommandStatus: String, Codable, Sendable {
  case completed, prepared, committed, partial, applied, uncertain, notObserved
  case needsPreparation, discarded, created, imported, observed, failed
}

/// Common wire metadata and process outcome. Domain payload fields stay with
/// their existing owners; CLI and MCP never reinterpret effects independently.
public enum FolioCommandResponse {
  @MainActor public static func make(command: String, body: [String: Any], namespace: String,
    workspaceID: UUID?, isError: Bool = false
  ) throws -> FolioKnowledgeToolResult {
    var object = body
    let ok = body["ok"] as? Bool ?? !isError
    let status: FolioCommandStatus
    if let raw = body["status"] as? String {
      guard let parsed = FolioCommandStatus(rawValue: raw) else {
        throw NSError(domain: "FolioCommandContract", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "도구가 정의하지 않은 결과 상태를 반환했습니다."])
      }
      status = parsed
    } else { status = !ok ? .failed : body["complete"] as? Bool == false ? .partial : .completed }
    object["schemaVersion"] = 1; object["command"] = command; object["ok"] = ok
    object["status"] = status.rawValue
    object["scope"] = ["host": namespace, "workspaceID": workspaceID?.uuidString.lowercased() as Any? ?? NSNull()]
    let bytes = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    // MCP includes the JSON as structured content and as text. A 1 MiB body
    // still fits the 4 MiB transport frame, including the second escaping pass.
    guard bytes.count <= 1024 * 1024 else {
      throw NSError(domain: "FolioCommandContract", code: 2,
        userInfo: [NSLocalizedDescriptionKey: "도구 결과가 너무 큽니다. 범위를 좁혀 다시 읽어 주세요."])
    }
    let code = (body["error"] as? [String: Any])?["code"] as? String
    let exit: Int32
    if [.applied, .uncertain].contains(status) { exit = 5 }
    else if [.notObserved, .needsPreparation].contains(status) || ["conflict", "changedSource"].contains(code ?? "") { exit = 3 }
    else if !ok || isError { exit = ["invalidInput", "unknownCommand", "invalidCursor"].contains(code ?? "") ? 2 : 4 }
    else { exit = 0 }
    return .init(json: String(decoding: bytes, as: UTF8.self), isError: isError || !ok, status: status, exitCode: exit)
  }

  public static func schemaJSON(for command: String) -> String {
    let string: [String: Any] = ["type": "string"]
    let strings: [String: Any] = ["type": "array", "items": string]
    let object: [String: Any] = ["type": "object"]
    let objects: [String: Any] = ["type": "array", "items": object]
    let nullableString: [String: Any] = ["type": ["string", "null"]]
    let ref: [String: Any] = ["type": "object", "properties": ["kind": ["enum": ["concept", "assertion"]], "recordID": string], "required": ["kind", "recordID"]]
    var properties: [String: Any] = [
      "schemaVersion": ["const": 1], "command": ["const": command], "ok": ["type": "boolean"],
      "status": ["enum": ["completed", "prepared", "committed", "partial", "applied", "uncertain", "notObserved", "needsPreparation", "discarded", "created", "imported", "observed", "failed"]],
      "scope": ["type": "object", "properties": ["host": string, "workspaceID": nullableString], "required": ["host", "workspaceID"]],
      "error": ["type": "object", "properties": ["code": string, "message": string], "required": ["code", "message"]],
      "planID": string, "operationID": string, "next": string, "receipt": object,
      "profileStatus": string, "profileOperationID": string, "complete": ["type": "boolean"],
      "coverageComplete": ["type": "boolean"], "nextCursor": nullableString, "diagnostics": strings,
      "node": object, "nodes": objects, "relations": objects, "directClaims": objects,
      "pendingPlans": strings, "artifact": object, "document": object, "documents": objects,
      "entries": objects, "trash": objects, "items": objects, "evidence": objects,
      "assertions": objects, "candidates": objects, "tables": objects,
      "coverage": object, "profile": object, "concepts": object,
      "differingFacets": strings, "missingFacets": strings, "reviewID": string,
      "paths": ["type": "array", "items": ["type": "array", "items": object]],
      "preview": object, "profilePreview": object, "profileChange": ["type": "boolean"],
      "sourceChanged": ["type": "boolean"], "sourceUndone": ["type": "boolean"],
      "resultRevision": string, "profileRevision": nullableString, "predicates": objects,
      "text": string, "revision": string, "origin": string, "evidenceID": string,
      "selectedDocumentID": nullableString, "quotationVerified": ["type": "boolean"],
      "documentID": string, "sourceRevision": string, "extraction": string, "omittedEvidenceIDs": strings,
      "from": ref, "to": ref, "issues": strings, "atomicSnapshot": ["type": "boolean"],
      "omittedCount": ["type": "integer", "minimum": 0], "maximumDepth": ["type": "integer", "minimum": 1]
    ]
    // Unknown additive domain fields remain forward-readable. Stable metadata
    // and every declared major payload field still have a machine schema.
    properties["node"] = ["anyOf": [ref, object]]
    if command == "folio_query" {
      properties["concept"] = object
      for key in ["choices", "claims", "inferences", "classification", "conflicts"] { properties[key] = objects }
    }
    let schema: [String: Any] = ["type": "object", "properties": properties,
      "required": ["schemaVersion", "command", "ok", "status", "scope"]]
    let bytes = try! JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
    return String(decoding: bytes, as: UTF8.self)
  }
}

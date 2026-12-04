import Foundation

enum FolioProductToolSchema {
  static let all: [FolioKnowledgeToolDescriptor] = {
    let text: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 262_144]
    let short: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 512]
    let revision: [String: Any] = ["type": "string", "pattern": "^[0-9a-f]{64}$"]
    func object(_ properties: [String: Any], _ required: [String] = []) -> [String: Any] {
      ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
    }
    func tool(_ name: String, _ description: String, _ schema: [String: Any], write: Bool = false, destructive: Bool = false) -> FolioKnowledgeToolDescriptor {
      let bytes = try! JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
      return .init(name: name, description: description, inputSchemaJSON: String(decoding: bytes, as: UTF8.self), readOnly: !write, destructive: destructive)
    }
    func branch(_ action: String, _ fields: [String: Any], _ required: [String]) -> [String: Any] {
      var values = fields; values["action"] = ["const": action]
      return object(values, ["action"] + required)
    }
    func choices(_ values: [[String: Any]]) -> [String: Any] { ["type": "object", "oneOf": values] }
    let strings: [String: Any] = ["type": "array", "items": short, "maxItems": 64]
    let evidence: [String: Any] = ["type": "array", "minItems": 1, "maxItems": 64,
      "items": object(["handle": short, "role": ["type": "string", "enum": ["support", "context", "refute"]]], ["handle"])]
    let citation = object(["evidenceID": short, "quote": ["type": "string", "minLength": 1, "maxLength": 16384]], ["evidenceID", "quote"])
    func sourcedText(_ length: Int) -> [String: Any] {
      object(["text": ["type": "string", "minLength": 1, "maxLength": length],
        "origin": ["type": "string", "enum": ["quoted", "interpretation"]],
        "citations": ["type": "array", "minItems": 1, "maxItems": 64, "items": citation]], ["text", "origin", "citations"])
    }
    let assertion = object(["statement": sourcedText(8192), "polarity": ["type": "string", "enum": ["unspecified", "affirmed", "negated"]],
      "conceptIDs": ["type": "array", "maxItems": 32, "uniqueItems": true, "items": short],
      "conditions": ["type": "array", "maxItems": 32, "items": sourcedText(2048)],
      "value": ["anyOf": [sourcedText(1024), ["type": "null"]]],
      "unit": ["anyOf": [sourcedText(1024), ["type": "null"]]],
      "edition": ["anyOf": [sourcedText(1024), ["type": "null"]]]], ["statement", "polarity", "conceptIDs", "conditions"])
    let source = choices([
      branch("create", ["path": short, "text": text], ["text"]),
      branch("edit", ["documentID": short, "expectedRevision": revision, "text": text], ["documentID", "expectedRevision", "text"]),
      branch("metadata", ["documentID": short, "expectedRevision": revision, "title": short, "tags": strings], ["documentID", "expectedRevision", "title"]),
      branch("sourcedConcept", ["name": short, "domain": ["type": "string", "maxLength": 256], "aliases": strings, "evidence": evidence], ["name", "evidence"]),
      branch("sourcedAssertion", ["assertion": assertion, "evidence": evidence], ["assertion", "evidence"]),
      branch("ocrMigration", ["reviewID": short, "replacementIDs": ["type": "array", "items": short, "minItems": 1, "maxItems": 8]], ["reviewID", "replacementIDs"])
    ])
    let file = choices([
      branch("createFolder", ["path": short], ["path"]),
      branch("move", ["path": short, "to": short, "expectedRevision": revision], ["path", "to", "expectedRevision"]),
      branch("trash", ["path": short, "expectedRevision": revision], ["path", "expectedRevision"]),
      branch("restore", ["trashID": short, "expectedRevision": revision], ["trashID", "expectedRevision"]),
      branch("purge", ["trashID": short, "expectedRevision": revision], ["trashID", "expectedRevision"])
    ])
    let transfer = choices([
      branch("begin", ["name": short, "size": ["type": "integer", "minimum": 0, "maximum": 268435456], "sha256": revision], ["name", "size", "sha256"]),
      branch("append", ["uploadID": short, "offset": ["type": "integer", "minimum": 0],
        "dataBase64": ["type": "string", "minLength": 1, "maxLength": 90000]], ["uploadID", "offset", "dataBase64"]),
      branch("finish", ["uploadID": short], ["uploadID"]), branch("abort", ["uploadID": short], ["uploadID"])
    ])
    let export = choices([
      object(["kind": ["const": "markdown"], "documentID": short, "expectedRevision": revision], ["kind", "documentID", "expectedRevision"]),
      object(["kind": ["const": "sourceZIP"]], ["kind"]), object(["kind": ["const": "knowledgeJSONLD"], "documentID": short], ["kind"])
    ])
    return [
      tool("folio_workspace", "Read the connected workspace identity and diagnostics. A host fixes its root; tools cannot switch paths.", object([:])),
      tool("folio_workspace_create", "Create only the absent workspace destination chosen by the host. Existing or partial folders are preserved.", object(["name": short], ["name"]), write: true),
      tool("folio_workspace_import", "Restore a host-admitted Folio ZIP into the fixed absent workspace destination. Never merge or replace an existing folder.", object(["fileID": short], ["fileID"]), write: true),
      tool("folio_documents", "List current documents with stable IDs, paths and revisions, twenty per page.", object(["cursor": short])),
      tool("folio_document_read", "Read exact current Markdown bytes and revision. Derived knowledge notes remain stored records, not verified primary quotations.", object(["documentID": short], ["documentID"])),
      tool("folio_library", "List visible notes or trash with current tree revisions. Paths remain inside the selected workspace.", object(["area": ["type": "string", "enum": ["notes", "trash"]], "cursor": short])),
      tool("folio_source_prepare", "Prepare create/edit/metadata, strict v1 sourcedConcept/sourcedAssertion, or reviewed OCR migration. Raw changes cannot overwrite or forge derived knowledge records. Execute only its returned planID.", source, write: true),
      tool("folio_file_prepare", "Prepare one folder creation, move, trash, restore or purge using the existing file journal. No source is changed until folio_execute. Existing items require the exact tree revision from folio_library. Moves preserve backlinks through the existing owner.", file, write: true),
      tool("folio_import_prepare", "Prepare a host-admitted Markdown or attachment import. The private grant survives restart; attachment copy and note commit remain separate observed effects.", object(["fileID": short], ["fileID"]), write: true),
      tool("folio_input", "Transfer a bounded private input file. A host client sends sequential base64 chunks; finish checks the announced size and SHA256 and returns fileID. This never imports source. Uploaded Markdown cannot inject derived knowledge metadata.", transfer, write: true),
      tool("folio_export", "Export committed Markdown, the source-only ZIP, or knowledge JSON-LD into a private artifact. Host-only output copying chooses any external destination.", export),
      tool("folio_artifact_read", "Read a bounded base64 chunk from this workspace's private exported artifact.", object([
        "artifactID": short, "offset": ["type": "integer", "minimum": 0], "length": ["type": "integer", "minimum": 1, "maximum": 131072]], ["artifactID"]))
    ]
  }()
}

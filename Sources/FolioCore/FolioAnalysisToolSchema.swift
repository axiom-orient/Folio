import Foundation

enum FolioAnalysisToolSchema {
  static let all: [FolioKnowledgeToolDescriptor] = {
    let short: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 512]
    let question: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 8192]
    let reference: [String: Any] = ["type": "object", "properties": ["kind": ["enum": ["concept", "assertion"]], "recordID": short], "required": ["kind", "recordID"], "additionalProperties": false]
    func object(_ fields: [String: Any], _ required: [String] = []) -> [String: Any] {
      ["type": "object", "properties": fields, "required": required, "additionalProperties": false]
    }
    func tool(_ name: String, _ description: String, _ input: [String: Any]) -> FolioKnowledgeToolDescriptor {
      let bytes = try! JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
      return .init(name: name, description: description, inputSchemaJSON: String(decoding: bytes, as: UTF8.self))
    }
    let scope: [String: Any] = ["conceptID": short, "documentID": short, "query": ["type": "string", "maxLength": 8192]]
    var search = scope; search["query"] = question; search["includeAssertions"] = ["type": "boolean"]; search["semantic"] = ["type": "boolean"]
    var assertions = scope; assertions["unit"] = short; assertions["edition"] = short
    let evidenceTarget: [[String: Any]] = [object(["handle": short], ["handle"]), object(["node": reference, "evidenceID": short], ["node", "evidenceID"])]
    let pdfInput: [String: Any] = ["type": "object", "oneOf": evidenceTarget.map { target in
      var target = target
      var properties = target["properties"] as! [String: Any]
      properties["action"] = ["type": "string", "enum": ["context", "preview", "structure"]]
      target["properties"] = properties; target["required"] = (target["required"] as! [String]) + ["action"]
      return target
    }]
    return [
      tool("folio_search", "Search current original sources and return exact quotations with reusable opaque evidence handles. Lexical by default. semantic=true uses only the host's configured on-device models; includeAssertions adds accepted sourced assertions.", object(search, ["query"])),
      tool("folio_assertions", "Read up to twenty accepted assertions verified against their original sources. Complete describes bounded coverage, not objective truth.", object(assertions)),
      tool("folio_compare", "Compare recorded wording and facets for one concept. Differences never infer contradiction, equivalence or unit conversion.", object(scope, ["conceptID"])),
      tool("folio_pdf", "Read verified evidence context, export its PDF preview, or inspect unreviewed table structure. Use a previously issued evidence handle or a node's own evidenceID.", pdfInput),
      tool("folio_graph", "Read the personal ontology profile and current graph validation, optionally restricted to documentID. Missing knowledge is not treated as false.", object(["documentID": short])),
      tool("folio_index", "Prepare the existing local derived knowledge index. Does not edit original files or activate a model.", object([:])),
      tool("folio_ocr_review", "Review a stored historical Apple OCR citation against the current OCR profile. Returns a bound reviewID for folio_source_prepare; never rewrites the saved citation automatically.", object([
        "notePath": short, "noteRevision": ["type": "string", "pattern": "^[0-9a-f]{64}$"], "attachmentPath": short,
        "pageIndex": ["type": "integer", "minimum": 0], "evidenceID": short], ["notePath", "noteRevision", "attachmentPath", "pageIndex", "evidenceID"]))
    ]
  }()
}

import Foundation
import FolioKnowledge
import FolioKnowledgeApple

extension FolioKnowledgeTools {
  func analysisCall(_ name: String, _ json: String) async throws -> [String: Any]? {
    switch name {
    case "folio_search": return try await searchSources(json)
    case "folio_assertions": return try await sourcedAssertions(json)
    case "folio_compare": return try await compareAssertions(json)
    case "folio_pdf": return try await inspectEvidence(json)
    case "folio_graph":
      let input = try KnowledgeToolInput(json, allowed: ["documentID"])
      let documentID = try input.string("documentID", maximum: 512)
      let profile = try await session.readKnowledgeProfile()
      let report = try await session.validateKnowledgeGraph(documentID: documentID)
      try requireContext()
      return ["ok": true, "profile": try jsonObject(profile.profile ?? .personal),
        "profileRevision": profile.revision as Any? ?? NSNull(), "complete": report.complete,
        "diagnostics": report.inventory.diagnostics, "issues": report.validation.issues.map(\.message),
        "atomicSnapshot": false, "selectedDocumentID": documentID as Any? ?? NSNull()]
    case "folio_index":
      _ = try KnowledgeToolInput(json, allowed: [])
      let coverage = try await session.prepareKnowledgeIndex()
      try requireContext()
      return ["ok": true, "complete": coverage.complete, "coverage": try jsonObject(coverage), "diagnostics": coverage.diagnostics]
    case "folio_ocr_review": return try await reviewOCR(json)
    default: return nil
    }
  }

  private func searchSources(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["query", "conceptID", "documentID", "includeAssertions", "semantic"], required: ["query"])
    let include = try input.boolean("includeAssertions"), semantic = try input.boolean("semantic")
    let query = try input.string("query", required: true)!
    let conceptID = try input.string("conceptID", maximum: 512)
    let documentID = try input.string("documentID", maximum: 512)
    let answer: WikiKnowledgeAnswer
    let inventory: WikiKnowledgeAssertionInventory?
    if include {
      let lookup = try await session.knowledgeLookup(query, documentID: documentID, useSemantic: semantic, conceptID: conceptID)
      answer = lookup.answer; inventory = lookup.assertions
    } else {
      answer = try await session.knowledgeAnswer(query, documentID: documentID, useSemantic: semantic, conceptID: conceptID); inventory = nil
    }
    try requireContext(); try ensureCommandResources()
    var result: [String: Any] = ["ok": true, "question": answer.question, "evidence": try answer.evidence.map { try evidenceResult($0) },
      "coverage": try jsonObject(answer.coverage), "complete": answer.coverage.complete && (inventory?.complete ?? true),
      "diagnostics": answer.coverage.diagnostics + (inventory?.diagnostics ?? []), "semanticUsed": answer.semanticUsed,
      "atomicSnapshot": false]
    if let concepts = answer.concepts { result["concepts"] = try jsonObject(concepts) }
    if let inventory { result["assertions"] = try inventory.records.map(sourcedRecord) }
    return result
  }

  private func sourcedAssertions(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["conceptID", "documentID", "query", "unit", "edition"])
    let value = try await session.knowledgeAssertions(conceptID: input.string("conceptID", maximum: 512),
      documentID: input.string("documentID", maximum: 512), unit: input.string("unit", maximum: 512),
      edition: input.string("edition", maximum: 512), query: input.string("query"))
    try requireContext(); try ensureCommandResources()
    return ["ok": true, "assertions": try value.records.map(sourcedRecord), "fingerprint": value.fingerprint,
      "complete": value.complete, "diagnostics": value.diagnostics, "atomicSnapshot": false]
  }

  private func compareAssertions(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["conceptID", "documentID", "query"], required: ["conceptID"])
    let value = try await session.compareKnowledgeAssertions(conceptID: input.string("conceptID", maximum: 512, required: true)!,
      documentID: input.string("documentID", maximum: 512), query: input.string("query"))
    try requireContext(); try ensureCommandResources()
    return ["ok": true, "conceptID": value.conceptID, "assertions": try value.records.map(sourcedRecord),
      "differingFacets": value.differingFacets.map(\.rawValue).sorted(), "missingFacets": value.missingFacets.map(\.rawValue).sorted(),
      "complete": value.complete, "diagnostics": value.diagnostics, "atomicSnapshot": false]
  }

  private func evidenceResult(_ value: WikiKnowledgeEvidence, verified: Bool = true) throws -> [String: Any] {
    evidenceMetadata(value).merging(["handle": try commandResources.rememberEvidence(value), "text": value.text,
      "origin": verified ? "verifiedQuotation" : "ocrUnreviewed", "quotationVerified": verified]) { _, value in value }
  }
  private func sourcedRecord(_ value: WikiKnowledgeAssertionRecord) throws -> [String: Any] {
    ["assertion": try jsonObject(value.assertion), "revision": value.revision, "path": value.relativePath,
      "evidence": try value.assertion.allEvidence.map { try evidenceResult($0) }]
  }
  private func resolveEvidence(_ input: KnowledgeToolInput) async throws -> WikiKnowledgeEvidence {
    try ensureCommandResources()
    if let handle = try input.string("handle", maximum: 512) {
      guard input.fields["node"] == nil, input.fields["evidenceID"] == nil else { throw WikiError.invalidSource("handle 또는 node와 evidenceID 중 하나를 사용해 주세요.") }
      return try commandResources.resolveEvidence(handle)
    }
    let ref = try input.reference("node", required: true)!
    let id = try input.string("evidenceID", maximum: 512, required: true)!
    let node = try await session.knowledgeGraphNode(ref)
    guard let value = evidence(node).first(where: { $0.id == id }) else { throw WikiError.invalidSource("이 기록에 연결된 근거만 열 수 있습니다.") }
    try requireContext(); return value
  }

  private func inspectEvidence(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["action", "handle", "node", "evidenceID"], required: ["action"])
    let action = try input.string("action", maximum: 32, required: true)!
    let evidence = try await resolveEvidence(input)
    switch action {
    case "context":
      let value = try await session.knowledgeEvidenceContext(evidence)
      try requireContext()
      return ["ok": true, "evidence": try value.evidence.map { try evidenceResult($0) }, "complete": value.complete, "diagnostics": value.diagnostics]
    case "preview":
      let value = try await session.previewKnowledgePDF(evidence)
      try requireContext()
      let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("folio-preview-" + UUID().uuidString.lowercased() + ".pdf")
      defer { try? FileManager.default.removeItem(at: temporary) }
      guard FileManager.default.createFile(atPath: temporary.path, contents: value.data, attributes: [.posixPermissions: 0o600]) else { throw WikiError.unavailable("PDF 미리보기를 준비하지 못했습니다.") }
      return ["ok": true, "artifact": try commandResources.registerArtifact(temporary, mimeType: "application/pdf"),
        "pageIndex": value.pageIndex, "label": value.label, "bounds": try jsonObject(value.bounds), "usesOCR": value.usesOCR]
    case "structure":
      let value = try await session.knowledgePDFStructure(evidence)
      try requireContext()
      let tables: [[String: Any]] = try value.tables.map { table in
        ["bounds": try jsonObject(table.bounds), "rowCount": table.rowCount, "columnCount": table.columnCount,
          "cells": try table.cells.map { cell -> [String: Any] in
            ["text": cell.text, "rows": [cell.rowRange.lowerBound, cell.rowRange.upperBound],
              "columns": [cell.columnRange.lowerBound, cell.columnRange.upperBound], "bounds": try jsonObject(cell.bounds)]
          }]
      }
      return ["ok": true, "tables": tables, "pageIndex": value.pageIndex, "label": value.label,
        "producer": value.producer, "extraction": "ocrUnreviewed", "complete": value.complete, "diagnostics": value.diagnostics]
    default: throw WikiError.invalidSource("근거 작업을 확인해 주세요.")
    }
  }

  private func reviewOCR(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["notePath", "noteRevision", "attachmentPath", "pageIndex", "evidenceID"],
      required: ["notePath", "noteRevision", "attachmentPath", "pageIndex", "evidenceID"])
    let notePath = try input.string("notePath", maximum: 512, required: true)!
    let noteRevision = try input.string("noteRevision", maximum: 64, required: true)!
    guard case .number(let number)? = input.fields["pageIndex"], let page = Int(number), page >= 0 else { throw WikiError.invalidSource("0부터 시작하는 페이지 번호가 필요합니다.") }
    guard let origin = try await session.savedAppleOCRCitation(notePath: notePath, noteRevision: noteRevision,
      attachmentPath: input.string("attachmentPath", maximum: 512, required: true)!, pageIndex: page,
      evidenceID: input.string("evidenceID", maximum: 512, required: true)!) else { throw WikiError.invalidSource("저장된 Apple OCR 인용을 찾을 수 없습니다.") }
    let value = try await session.reviewOCRCitationMigration(origin)
    try requireContext(); try ensureCommandResources()
    return ["ok": true, "reviewID": try commandResources.rememberOCRReview(value, notePath: notePath, noteRevision: noteRevision),
      "historicalText": origin.evidence.text, "historicalOrigin": "storedOCRTranscript",
      "candidates": try value.candidates.map { try evidenceResult($0, verified: false) }, "automaticMigration": false]
  }
}

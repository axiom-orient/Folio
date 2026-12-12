import CoreGraphics
import Darwin
import Foundation
import os
import Testing
import FolioKnowledge
@testable import FolioKnowledgeApple
@testable import FolioOCR

@Suite(.serialized) struct OfflineOCRTests {
  @Test func koreanColumnsAndFormulaKeepTheirOriginalEvidence() async throws {
    let fixture = try KnowledgeFixture(pdfOCRProvider: FolioPaddleOCR()); defer { fixture.remove() }
    let url = try #require(Bundle.module.url(forResource: "OfflineOCRCorpus", withExtension: "pdf", subdirectory: "Fixtures"))
    let original = try Data(contentsOf: url)
    let pdf = fixture.root.appendingPathComponent("attachments/corpus.pdf")
    try original.write(to: pdf)
    try fixture.write("---\nid: corpus\n---\n# Corpus\n[Original](../attachments/corpus.pdf)\n", path: "notes/corpus.md")
    let inventory = try await fixture.workspace.knowledgeInventory()
    let source = try #require(inventory.sources.first { $0.kind == .pdf })
    let before = ocrMemory()
    let start = ProcessInfo.processInfo.systemUptime
    let material = try await fixture.workspace.knowledgeBlocks(for: source)
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    let afterExtraction = ocrMemory()
    #expect(!material.recognitionFailed)
    let ocr = material.evidence.filter { $0.pdfRegion?.kind == .ocrUnreviewed }
    print("OCR_COLUMNS_MATH_LITERALS \(ocr.map(\.text))")
    let quartz = try #require(ocr.first { $0.text.contains("Quartz") })
    #expect(!quartz.text.contains("Cobalt"))
    let cobalt = try #require(ocr.first { $0.text.contains("Cobalt") })
    guard case .pdf(_, _, _, _, let quartzBounds) = quartz.location,
          case .pdf(_, _, _, _, let cobaltBounds) = cobalt.location else { Issue.record("Expected PDF bounds"); return }
    let left = try #require(quartzBounds.first), right = try #require(cobaltBounds.first)
    #expect(left.x < right.x)
    #expect(ocr.contains { $0.text == "energy E = m c^2" })
    #expect(ocr.contains { $0.text.replacingOccurrences(of: " ", with: "") == "F=mass*acceleration" })
    let korean = try #require(ocr.first { $0.text == "한국어 근거를 확인합니다" })
    #expect(try await fixture.workspace.readKnowledgeEvidence(korean) == korean.text)
    let preview = try await fixture.workspace.previewKnowledgePDF(korean)
    #expect(preview.data == original && preview.pageIndex == 0 && preview.usesOCR)
    struct Descriptor: Codable { let text: String; let location: WikiKnowledgeLocation; let pdfRegion: WikiPDFEvidenceRegion }
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    let descriptor = Descriptor(text: korean.text, location: korean.location, pdfRegion: try #require(korean.pdfRegion))
    let quoteURL = try #require(Bundle.module.url(forResource: "OfflineOCRQuotation", withExtension: "json", subdirectory: "Fixtures"))
    let saved = try JSONDecoder().decode(Descriptor.self, from: Data(contentsOf: quoteURL))
    #expect(descriptor.text == saved.text && descriptor.location == saved.location && descriptor.pdfRegion == saved.pdfRegion)
    print("OCR_PORTABLE_QUOTE " + String(decoding: try encoder.encode(descriptor), as: UTF8.self))
    let metrics: [String: Any] = ["scope": "Mac Swift Testing process, not an iPhone",
      "firstExtractionSeconds": elapsed, "beforeBytes": before, "afterFirstExtractionBytes": afterExtraction,
      "afterQuoteRechecksBytes": ocrMemory()]
    print("OCR_MAC_METRICS " + String(decoding: try JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys]), as: UTF8.self))
    #expect(try Data(contentsOf: pdf) == original)
    await fixture.workspace.close()
  }

  @Test func koreanScanUsesOfflineProducerAndReopensItsOriginalBounds() async throws {
    let fixture = try KnowledgeFixture(pdfOCRProvider: FolioPaddleOCR()); defer { fixture.remove() }
    let original = try makeScannedNotebook()
    let pdf = fixture.root.appendingPathComponent("attachments/lab.pdf")
    try original.write(to: pdf)
    try fixture.write("---\nid: lab\n---\n# 실험 자료\n[PDF](../attachments/lab.pdf)\n", path: "notes/lab.md")
    let query = WikiKnowledgeQuery(workspace: fixture.workspace)
    let inventory = try await fixture.workspace.knowledgeInventory()
    let source = try #require(inventory.sources.first { $0.kind == .pdf })
    let diagnostic = try await fixture.workspace.knowledgeBlocks(for: source)
    print("OCR_KOREAN_MATERIAL \(diagnostic.evidence.map(\.text)) failed=\(diagnostic.recognitionFailed)")
    let answer = try await query.answer("실험", documentID: "lab")
    let hit = try #require(answer.evidence.first { $0.pdfRegion?.kind == .ocrUnreviewed })
    #expect(hit.text.contains("실험") && hit.text.contains("결과") && hit.text.contains("확인"))
    #expect(hit.pdfRegion?.producer.contains("paddleocr-v5") == true)
    #expect(try await fixture.workspace.readKnowledgeEvidence(hit) == hit.text)
    let preview = try await fixture.workspace.previewKnowledgePDF(hit)
    #expect(preview.data == original && preview.pageIndex == 1 && preview.usesOCR)
    let box = try #require(preview.bounds.first)
    #expect(box.isNormalized && box.x > 0.13 && box.x < 0.2 && box.y > 0.69 && box.y < 0.76)
    print("OCR_KOREAN_LITERAL \(hit.text)")
    #expect(try Data(contentsOf: pdf) == original)
    await fixture.workspace.close()
  }

  @Test func tableMeasurementsKeepExactPositionsAndLegacyProducerOwnership() async throws {
    let fixture = try KnowledgeFixture(pdfOCRProvider: FolioPaddleOCR()); defer { fixture.remove() }
    let original = try structureTablePDF()
    let pdf = fixture.root.appendingPathComponent("attachments/tables.pdf")
    try original.write(to: pdf)
    try fixture.write("---\nid: tables\n---\n# Tables\n[Original](../attachments/tables.pdf)\n", path: "notes/tables.md")
    let inventory = try await fixture.workspace.knowledgeInventory()
    let source = try #require(inventory.sources.first { $0.kind == .pdf })
    let material = try await fixture.workspace.knowledgeBlocks(for: source)
    print("OCR_TABLE_LITERALS \(material.evidence.filter { $0.pdfRegion?.kind == .ocrUnreviewed }.map(\.text))")
    let all = material.evidence.filter { $0.pdfRegion?.kind == .ocrUnreviewed }.map(\.text).joined(separator: "\n")
    for literal in ["Copper", "42", "Silver", "65", "OutsideOnly", "999", "Other", "88", "W/(m K)"] {
      #expect(all.contains(literal), "Missing original table field: \(literal)")
    }
    let copper = try #require(material.evidence.first { $0.pdfRegion?.kind == .ocrUnreviewed && $0.text.contains("Copper") })
    #expect(copper.text.contains("42") && copper.text.contains("W/(m K)"))
    let current = try await fixture.workspace.previewKnowledgePDF(copper)
    #expect(current.data == original && current.pageIndex == 0)
    #expect(try await fixture.workspace.readKnowledgeEvidence([copper, copper]) == [copper.text, copper.text])
    // The legacy descriptor remains Apple-owned. Actual Apple reinspection was
    // qualified separately and still hit E5RT Code 13; do not retry it here or
    // certify operational legacy availability from a different recognizer.
    struct Legacy: Decodable { let text: String; let location: WikiKnowledgeLocation; let pdfRegion: WikiPDFEvidenceRegion }
    let url = try #require(Bundle.module.url(forResource: "LegacyAutoOCRQuotation", withExtension: "json", subdirectory: "Fixtures"))
    let old = try JSONDecoder().decode(Legacy.self, from: Data(contentsOf: url))
    #expect(WikiPDFOCRProfile.apple.accepts(old.pdfRegion))
    #expect(!WikiPDFOCRProfile(provider: FolioPaddleOCR()).accepts(old.pdfRegion))
    let spy = CountingOCR()
    let other = try WikiWorkspace(root: fixture.root, localStateDirectory: fixture.base.appendingPathComponent("Other"), pdfOCRProvider: spy)
    let otherInventory = try await other.knowledgeInventory()
    let otherSource = try #require(otherInventory.sources.first { $0.kind == .pdf })
    let unavailable = WikiKnowledgeEvidence(id: copper.id, text: copper.text, source: otherSource,
      location: copper.location, pdfRegion: copper.pdfRegion)
    await #expect(throws: WikiError.unavailable("이 인용을 읽는 OCR을 사용할 수 없습니다.")) { try await other.previewKnowledgePDF(unavailable) }
    #expect(spy.calls == 0)
    await other.close()
    #expect(try Data(contentsOf: pdf) == original)
    await fixture.workspace.close()
  }

  @Test func changedModelBytesAreRejectedBeforeRecognition() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    for file in ["det.mnn", "rec.mnn", "ppocrv5_korean_dict.txt"] { try Data("wrong model".utf8).write(to: base.appendingPathComponent(file)) }
    let image = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage())
    let recognizer = FolioPaddleOCR(modelDirectory: base)
    #expect(throws: WikiError.unavailable("OCR 모델이 등록된 버전과 다릅니다.")) { try recognizer.recognize(image) }
  }
}

private func ocrMemory() -> [String: UInt64] {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
  let status = withUnsafeMutablePointer(to: &info) { pointer in
    pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
      task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
    }
  }
  guard status == KERN_SUCCESS else { return [:] }
  return ["physicalFootprint": info.phys_footprint, "processPeakPhysicalFootprint": UInt64(max(0, info.ledger_phys_footprint_peak))]
}

private final class CountingOCR: WikiPDFOCRProvider {
  let identifier = "test-counting-ocr.v1"
  private let count = OSAllocatedUnfairLock(initialState: 0)
  var calls: Int { count.withLock { $0 } }
  func recognize(_ image: CGImage) throws -> [WikiPDFOCRObservation] { count.withLock { $0 += 1 }; return [] }
}

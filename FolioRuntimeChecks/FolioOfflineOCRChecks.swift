#if os(iOS)
import Darwin
import Foundation
import XCTest
import FolioKnowledge
import FolioKnowledgeApple
import FolioOCR

/// A single scanned, synthetic original shared with the Mac contract test.
/// Exercises the native iOS slice, Korean/math/columns, and exact saved locations.
@MainActor final class FolioOfflineOCRChecks: XCTestCase {
  func testKoreanAndFormulaWithNativeCPUOCR() async throws {
    let bundle = Bundle(for: Self.self)
    let pdfURL = try XCTUnwrap(bundle.url(forResource: "OfflineOCRCorpus", withExtension: "pdf"))
    let bytes = try Data(contentsOf: pdfURL)
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolioOCR-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("Source")
    try WikiWorkspace.create(at: root, name: "Offline OCR check")
    let original = root.appendingPathComponent("attachments/corpus.pdf")
    try bytes.write(to: original)
    try Data("---\nid: corpus\n---\n# Corpus\n[Original](../attachments/corpus.pdf)\n".utf8)
      .write(to: root.appendingPathComponent("notes/corpus.md"))
    let workspace = try WikiWorkspace(root: root, localStateDirectory: base.appendingPathComponent("State"), pdfOCRProvider: FolioPaddleOCR())
    let inventory = try await workspace.knowledgeInventory()
    let source = try XCTUnwrap(inventory.sources.first { $0.kind == .pdf })
    let before = Self.footprint()
    let start = ProcessInfo.processInfo.systemUptime
    let material = try await workspace.knowledgeBlocks(for: source)
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    let afterExtraction = Self.footprint()
    XCTAssertEqual(material.unreadablePages, 0)
    let evidence = material.evidence.filter { $0.pdfRegion?.kind == .ocrUnreviewed }
    let texts = evidence.map(\.text)
    XCTAssertTrue(texts.contains("한국어 근거를 확인합니다"), texts.description)
    XCTAssertTrue(texts.contains("energy E = m c^2"), texts.description)
    XCTAssertTrue(texts.contains { $0.replacingOccurrences(of: " ", with: "") == "F=mass*acceleration" }, texts.description)
    let quartz = try XCTUnwrap(evidence.first { $0.text.contains("Quartz") })
    let cobalt = try XCTUnwrap(evidence.first { $0.text.contains("Cobalt") })
    XCTAssertFalse(quartz.text.contains("Cobalt"))
    guard case .pdf(_, _, _, _, let left) = quartz.location,
      case .pdf(_, _, _, _, let right) = cobalt.location else { return XCTFail("Missing PDF locations") }
    XCTAssertLessThan(try XCTUnwrap(left.first).x, try XCTUnwrap(right.first).x)
    // This descriptor was produced on Mac from these exact PDF bytes. Only its
    // workspace identity is rebound; text, producer, hashes and bounds stay exact.
    struct Descriptor: Decodable { let text: String; let location: WikiKnowledgeLocation; let pdfRegion: WikiPDFEvidenceRegion }
    let quoteURL = try XCTUnwrap(bundle.url(forResource: "OfflineOCRQuotation", withExtension: "json"))
    let descriptor = try JSONDecoder().decode(Descriptor.self, from: Data(contentsOf: quoteURL))
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    var identity = Data(source.indexRevision.utf8)
    identity.append(try encoder.encode(descriptor.location)); identity.append(try encoder.encode(descriptor.pdfRegion))
    identity.append(contentsOf: descriptor.text.utf8)
    let saved = WikiKnowledgeEvidence(id: SourceDigest.sha256(identity), text: descriptor.text, source: source,
      location: descriptor.location, pdfRegion: descriptor.pdfRegion)
    let rechecked = try await workspace.readKnowledgeEvidence(saved)
    XCTAssertEqual(rechecked, descriptor.text)
    let preview = try await workspace.previewKnowledgePDF(saved)
    guard case .pdf(_, _, _, _, let savedBounds) = saved.location else { return XCTFail("Missing saved PDF location") }
    XCTAssertEqual(preview.data, bytes); XCTAssertEqual(preview.pageIndex, 0)
    XCTAssertEqual(preview.bounds, savedBounds); XCTAssertTrue(preview.usesOCR)
    XCTAssertEqual(try Data(contentsOf: original), bytes)
    let record: [String: Any] = ["scope": "iOS Simulator test-host process, not physical iPhone",
      "texts": texts, "firstExtractionSeconds": elapsed, "beforeBytes": before,
      "afterFirstExtractionBytes": afterExtraction, "afterQuoteRechecksBytes": Self.footprint(),
      "macQuotationExactRecheck": true, "sourceBytesUnchanged": true]
    let data = try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
    let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
    attachment.name = "FolioOfflineOCR.json"; attachment.lifetime = .keepAlways; add(attachment)
    print("FOLIO_OFFLINE_OCR " + String(decoding: data, as: UTF8.self))
    await workspace.close()
  }

  static func footprint() -> [String: UInt64] {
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
}
#endif

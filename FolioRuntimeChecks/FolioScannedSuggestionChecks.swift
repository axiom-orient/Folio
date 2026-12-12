#if os(iOS)
import CoreGraphics
import Foundation
import FoundationModels
import os
import XCTest
import FolioKnowledge
import FolioKnowledgeApple
import FolioOCR
import FolioOntology

@MainActor final class FolioScannedSuggestionChecks: XCTestCase {
  func testLongKoreanScanResumesAndReopensAdoptedEvidence() async throws {
    let bundle = Bundle(for: Self.self)
    let pdfURL = try XCTUnwrap(bundle.url(forResource: "OfflineOCRCorpus", withExtension: "pdf"))
    let inputBytes = try Data(contentsOf: pdfURL)
    let pageCount = 24
    let scannedPDF = try repeatedScan(inputBytes, count: pageCount)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Folio-Scanned-QA-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let root = folder.appendingPathComponent("Originals")
    let state = folder.appendingPathComponent("State")
    try WikiWorkspace.create(at: root, name: "합성 QA 자료")
    let attachment = root.appendingPathComponent("attachments/scan.pdf")
    try scannedPDF.write(to: attachment)
    try writeNote("scan", title: "스캔 자료", body: "[스캔 원문](../attachments/scan.pdf)", root: root)
    try writeNote("note", title: "노트", body: "한국어 근거를 확인합니다", root: root)
    let ocr = InstrumentedOCR()
    let workspace = try WikiWorkspace(root: root, localStateDirectory: state, pdfOCRProvider: ocr)
    let sources = try await workspace.knowledgeSuggestionSources(documentID: "scan")
    let source = try XCTUnwrap(sources.first { $0.kind == .pdf })
    let before = FolioOfflineOCRChecks.footprint()
    let started = ProcessInfo.processInfo.systemUptime
    let provider = LiteralSuggestions()
    var checkpoint = try await workspace.generateKnowledgeSuggestions(for: source, provider: provider, maximumBatches: 1)
    for _ in 0..<20 where checkpoint.processedSections == 0 {
      checkpoint = try await workspace.generateKnowledgeSuggestions(for: source, provider: provider, maximumBatches: 1)
    }
    XCTAssertGreaterThan(checkpoint.processedSections, 0)
    XCTAssertFalse(checkpoint.finished)
    let coldSeconds = ProcessInfo.processInfo.systemUptime - started
    let firstStepOCRCalls = ocr.calls
    let checkpointIDs = checkpoint.candidates.map(\.id)
    XCTAssertFalse(checkpointIDs.isEmpty)

    let gate = CancelledExtraction()
    let interrupted = Task { try await workspace.generateKnowledgeSuggestions(for: source, provider: gate, maximumBatches: 1) }
    try await gate.waitUntilEntered()
    let cancellationStart = ProcessInfo.processInfo.systemUptime
    interrupted.cancel()
    do {
      _ = try await interrupted.value
      XCTFail("Expected cancellation in an uncheckpointed batch")
    } catch is CancellationError {}
    let cancellationSeconds = ProcessInfo.processInfo.systemUptime - cancellationStart
    await workspace.close()

    let reopened = try WikiWorkspace(root: root, localStateDirectory: state, pdfOCRProvider: ocr)
    let saved = try await reopened.knowledgeSuggestionReview(for: source)
    XCTAssertEqual(saved.processedSections, checkpoint.processedSections)
    XCTAssertEqual(saved.candidates.map(\.id), checkpointIDs)

    let resumeStart = ProcessInfo.processInfo.systemUptime
    let beforeResumeCalls = ocr.calls
    var completed = saved
    while !completed.finished {
      completed = try await reopened.generateKnowledgeSuggestions(for: source, provider: provider)
    }
    let resumeSeconds = ProcessInfo.processInfo.systemUptime - resumeStart
    XCTAssertEqual(completed.processedSections, pageCount)
    XCTAssertFalse(completed.incomplete)
    XCTAssertEqual(Set(completed.candidates.map(\.id)).count, completed.candidates.count)
    let afterScan = FolioOfflineOCRChecks.footprint()
    let afterScanCalls = ocr.calls

    let noteSources = try await reopened.knowledgeSuggestionSources(documentID: "note")
    let note = try XCTUnwrap(noteSources.first)
    let noteResults = try await reopened.generateKnowledgeSuggestions(for: note, provider: provider)
    let noteConcept = try XCTUnwrap(noteResults.candidates.first { $0.concept?.name == "한국어" })
    let noteCreated = try await reopened.reviewKnowledgeSuggestion(noteConcept.id, source: note,
      decision: .createConcept(name: "한국어", kind: .concept, domain: "언어"))
    let existingID = try XCTUnwrap(noteCreated.candidates.first { $0.id == noteConcept.id }?.recordID)
    let record = try await reopened.readKnowledgeConcept(id: existingID)

    let pdfConcept = try XCTUnwrap(completed.candidates.first { $0.concept?.name == "한국어" })
    let pdfObject = try XCTUnwrap(completed.candidates.first { $0.concept?.name == "근거" })
    let pdfRelation = try XCTUnwrap(completed.candidates.first { $0.relation != nil })
    _ = try await reopened.reviewKnowledgeSuggestion(pdfConcept.id, source: source,
      decision: .linkConcept(id: existingID, revision: record.revision, as: .mention))
    let created = try await reopened.reviewKnowledgeSuggestion(pdfObject.id, source: source,
      decision: .createConcept(name: "근거", kind: .concept, domain: "읽기"))
    let objectID = try XCTUnwrap(created.candidates.first { $0.id == pdfObject.id }?.recordID)
    let current = try await reopened.readKnowledgeConcept(id: existingID)
    let object = try await reopened.readKnowledgeConcept(id: objectID)
    let relationship = try XCTUnwrap(pdfRelation.relation)
    let adopted = try await reopened.reviewKnowledgeSuggestion(pdfRelation.id, source: source,
      decision: .acceptRelation(predicate: relationship.predicate,
        endpointRevisions: [existingID: current.revision, objectID: object.revision]))
    let assertionID = try XCTUnwrap(adopted.candidates.first { $0.id == pdfRelation.id }?.recordID)
    let map = try await reopened.knowledgeMapPage(focus: .init(kind: .concept, recordID: existingID))
    XCTAssertEqual(map.connections.map(\.id), [assertionID])
    let edge = try XCTUnwrap(map.connections.first)
    let evidence = try XCTUnwrap(edge.record.assertion.allEvidence.first)
    let preview = try await reopened.previewKnowledgePDF(evidence)
    XCTAssertEqual(preview.pageIndex, 0)
    XCTAssertTrue(preview.usesOCR)
    XCTAssertEqual(preview.data, scannedPDF)
    let noteOriginal = try await reopened.readKnowledgeEvidence(noteConcept.evidence)
    XCTAssertEqual(noteOriginal, noteConcept.evidence.text)
    XCTAssertEqual(try Data(contentsOf: attachment), scannedPDF)

    let modelAvailability = if #available(iOS 26.4, *) {
      String(describing: SystemLanguageModel.default.availability)
    } else { "requires iOS 26.4" }
    let metrics: [String: Any] = [
      "schemaVersion": 1, "os": ProcessInfo.processInfo.operatingSystemVersionString,
      "systemModelAvailability": modelAvailability,
      "suggestionProvider": provider.identifier, "ocrProvider": ocr.identifier,
      "pages": pageCount, "pdfBytes": scannedPDF.count, "initialSeconds": coldSeconds,
      "resumeSeconds": resumeSeconds, "cancellationSeconds": cancellationSeconds,
      "initialOCRCalls": firstStepOCRCalls, "resumeOCRCalls": afterScanCalls - beforeResumeCalls,
      "checkpointPageCount": saved.processedSections, "beforeBytes": before, "afterScanBytes": afterScan,
      "mapOriginalPage": preview.pageIndex, "candidateCount": completed.candidates.count
    ]
    let bytes = try JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys])
    let artifact = XCTAttachment(data: bytes, uniformTypeIdentifier: "public.json")
    artifact.name = "FolioScannedSuggestionMetrics.json"; artifact.lifetime = .keepAlways
    add(artifact)
    print("FOLIO_SCANNED_SUGGESTIONS " + String(decoding: bytes, as: UTF8.self))
    await reopened.close()
  }

  private func writeNote(_ id: String, title: String, body: String, root: URL) throws {
    try Data("---\nid: \(id)\n---\n# \(title)\n\(body)\n".utf8)
      .write(to: root.appendingPathComponent("notes/\(id).md"))
  }

  private func repeatedScan(_ input: Data, count: Int) throws -> Data {
    let provider = try XCTUnwrap(CGDataProvider(data: input as CFData))
    let original = try XCTUnwrap(CGPDFDocument(provider)?.page(at: 1))
    let output = NSMutableData()
    let consumer = try XCTUnwrap(CGDataConsumer(data: output))
    var bounds = original.getBoxRect(.mediaBox)
    let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
    for _ in 0..<count {
      context.beginPDFPage(nil)
      context.drawPDFPage(original)
      context.endPDFPage()
    }
    context.closePDF()
    return output as Data
  }
}

private final class InstrumentedOCR: WikiPDFOCRProvider {
  private let underlying = FolioPaddleOCR()
  private let count = OSAllocatedUnfairLock(initialState: 0)
  var identifier: String { underlying.identifier }
  var calls: Int { count.withLock { $0 } }

  func recognize(_ image: CGImage) throws -> [WikiPDFOCRObservation] {
    count.withLock { $0 += 1 }
    return try underlying.recognize(image)
  }
}

private struct LiteralSuggestions: WikiKnowledgeSuggestionProvider {
  let identifier = "folio.qa.deterministic-korean.v1"
  func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
    let quote = "한국어 근거를 확인합니다"
    guard let block = input.blocks.first(where: { $0.text.contains(quote) }) else { return .init(concepts: [], relations: []) }
    return .init(concepts: [
      .init(key: 0, name: "한국어", kind: .concept, block: block.key, quote: quote),
      .init(key: 1, name: "근거", kind: .concept, block: block.key, quote: quote)
    ], relations: [
      .init(subject: 0, object: 1, predicate: "확인한다", definition: "텍스트가 근거의 확인을 언급한다.",
        polarity: .affirmed, block: block.key, quote: quote)
    ])
  }
}

private actor CancelledExtraction: WikiKnowledgeSuggestionProvider {
  nonisolated let identifier = "folio.qa.cancellation.v1"
  private var entered = false
  func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
    entered = true
    try await Task.sleep(for: .seconds(45))
    return .init(concepts: [], relations: [])
  }

  func waitUntilEntered() async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while !entered && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    if !entered { throw CancellationError() }
  }
}
#endif

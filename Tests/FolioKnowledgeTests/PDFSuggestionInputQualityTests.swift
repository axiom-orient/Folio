import CoreGraphics
import FolioKnowledge
import FolioOCR
import Foundation
import ImageIO
import os
import Testing
@testable import FolioKnowledgeApple

@Suite struct PDFSuggestionInputQualityTests {
  @Test func excludesWeakTextBeforeAnyModelCallAndPreservesMixedPageCheckpoint() async throws {
    let ocr = QualityFixtureOCR()
    let fixture = try KnowledgeFixture(pdfOCRProvider: ocr)
    defer { fixture.remove() }
    let original = try rasterPDF(widths: [300, 400, 500])
    let source = try await install(original, in: fixture)
    let model = CapturingSuggestionModel()
    let first = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: model, maximumBatches: 1)

    #expect(first.processedSections == 1 && !first.finished)
    #expect(first.pdfInputIssues.map(\.pageIndex) == [0])
    #expect(first.pdfInputIssues.first?.hasUsableInput == false)
    #expect(model.callCount == 0)

    await fixture.workspace.close()
    let reopened = try WikiWorkspace(root: fixture.root, localStateDirectory: fixture.base.appendingPathComponent("State"),
      pdfOCRProvider: ocr)
    let checkpoint = try await reopened.knowledgeSuggestionReview(for: source)
    #expect(checkpoint.pdfInputIssues.map(\.pageIndex) == [0])
    let completed = try await reopened.generateKnowledgeSuggestions(for: source, provider: model)
    #expect(completed.finished && completed.incomplete && completed.processedSections == 3)
    #expect(completed.pdfInputIssues.map(\.pageIndex) == [0, 1])
    #expect(completed.pdfInputIssues.map(\.hasUsableInput) == [false, true])
    #expect(completed.pdfInputIssues.map(\.excludedBlocks) == [1, 2])
    #expect(completed.pdfInputIssues.allSatisfy { $0.reason == .insufficientQuality })
    #expect(model.received == [QualityFixtureOCR.clean, QualityFixtureOCR.clean])
    // Existing evidence remains independently reopenable, even for a region
    // withheld from the automatic model.
    let originalMaterial = try await reopened.knowledgeBlocks(for: source)
    let weak = try #require(originalMaterial.evidence.first { $0.text == QualityFixtureOCR.weak })
    #expect(try await reopened.readKnowledgeEvidence(weak) == QualityFixtureOCR.weak)
    #expect(try await reopened.previewKnowledgePDF(weak).data == original)
    await reopened.close()
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["FOLIO_QUALITY_REAL_PDF"] != nil))
  func actualKoreanScanKeepsUsableTextAndSeverelyDegradedPageNeverCallsModel() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["FOLIO_QUALITY_REAL_PDF"])
    let rasterPath = try #require(ProcessInfo.processInfo.environment["FOLIO_QUALITY_DEGRADED_RASTER"])
    let fixture = try KnowledgeFixture(pdfOCRProvider: FolioPaddleOCR())
    defer { fixture.remove() }
    let original = try Data(contentsOf: URL(fileURLWithPath: path))
    let current = try await install(original, in: fixture)
    let model = CapturingSuggestionModel()
    var report = try await fixture.workspace.knowledgeSuggestionReview(for: current)
    for _ in 0..<16 where !report.finished {
      report = try await fixture.workspace.generateKnowledgeSuggestions(for: current, provider: model, maximumBatches: 16)
    }
    print("REAL_SCAN_QUALITY pages=\(report.processedSections) eligibleBlocks=\(model.received.count)",
      report.pdfInputIssues.map { ($0.pageIndex + 1, $0.reason.rawValue, $0.excludedBlocks, $0.hasUsableInput) })
    #expect(report.finished && report.processedSections == 4)
    #expect(!model.received.isEmpty)
    #expect(report.pdfInputIssues.contains { $0.hasUsableInput && $0.excludedBlocks > 0 })

    let imageSource = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: rasterPath) as CFURL, nil))
    let raster = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
    let degraded = try rasterPDF(widths: [600], image: raster)
    let badSource = try await install(degraded, in: fixture, name: "degraded")
    let badModel = CapturingSuggestionModel()
    let blocked = try await fixture.workspace.generateKnowledgeSuggestions(for: badSource, provider: badModel)
    print("DEGRADED_SCAN_QUALITY raster=\(raster.width)x\(raster.height) calls=\(badModel.callCount)",
      blocked.pdfInputIssues.map(\.reason.rawValue))
    #expect(blocked.finished && blocked.incomplete && blocked.processedSections == 1)
    #expect(blocked.pdfInputIssues.count == 1 && blocked.pdfInputIssues.first?.hasUsableInput == false)
    #expect(badModel.callCount == 0)
    #expect(try Data(contentsOf: fixture.root.appendingPathComponent("attachments/degraded.pdf")) == degraded)
    await fixture.workspace.close()
  }

  private func install(_ bytes: Data, in fixture: KnowledgeFixture, name: String = "quality") async throws
    -> WikiKnowledgeSource {
    try bytes.write(to: fixture.root.appendingPathComponent("attachments/\(name).pdf"))
    try fixture.write("---\nid: \(name)\n---\n# Quality\n[PDF](../attachments/\(name).pdf)\n", path: "notes/\(name).md")
    let sources = try await fixture.workspace.knowledgeSuggestionSources(documentID: name)
    return try #require(sources.first { $0.kind == .pdf })
  }

  private func rasterPDF(widths: [CGFloat], image: CGImage? = nil) throws -> Data {
    let data = NSMutableData()
    let consumer = try #require(CGDataConsumer(data: data))
    var media = CGRect(x: 0, y: 0, width: 500, height: 650)
    let context = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
    for width in widths {
      var page = CGRect(x: 0, y: 0, width: width, height: 650)
      let bounds = withUnsafeBytes(of: &page) { Data($0) }
      context.beginPDFPage([kCGPDFContextMediaBox as String: bounds] as CFDictionary)
      if let image { context.draw(image, in: page) }
      context.endPDFPage()
    }
    context.closePDF()
    return data as Data
  }
}

private struct QualityFixtureOCR: WikiPDFOCRProvider {
  let identifier = "fixture-quality-pages"
  static let weak = "판독 오류가 있을 수 있는 흐린 글자"
  static let clean = "원문의 선명하고 충분히 길게 판독된 한국어 본문입니다"

  func recognize(_ image: CGImage) throws -> [WikiPDFOCRObservation] {
    let top = WikiPDFBounds(x: 0.1, y: 0.7, width: 0.55, height: 0.04)
    let bottom = WikiPDFBounds(x: 0.1, y: 0.45, width: 0.55, height: 0.04)
    let weak = WikiPDFOCRObservation(text: Self.weak, bounds: top, recognitionConfidence: 0.7)
    let clean = WikiPDFOCRObservation(text: Self.clean, bounds: bottom, recognitionConfidence: 0.97)
    let corrupt = WikiPDFOCRObservation(text: "복원할 수 없는 \u{FFFD} 문자", bounds:
      .init(x: 0.1, y: 0.2, width: 0.55, height: 0.04), recognitionConfidence: 0.98)
    switch image.width {
    case ...950: return [weak]
    case ...1250: return [weak, clean, corrupt]
    default: return [clean]
    }
  }
}

private final class CapturingSuggestionModel: WikiKnowledgeSuggestionProvider {
  let identifier = "fixture-quality-capturing-model"
  let maximumBlocksPerRequest = 12
  private let captured = OSAllocatedUnfairLock<[[String]]>(initialState: [])
  var callCount: Int { captured.withLock { $0.count } }
  var received: [String] { captured.withLock { $0.flatMap { $0 } } }

  func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
    captured.withLock { $0.append(input.blocks.map(\.text)) }
    return .init(concepts: [], relations: [])
  }
}

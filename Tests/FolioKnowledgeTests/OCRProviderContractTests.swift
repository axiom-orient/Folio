import CoreGraphics
import Foundation
import PDFKit
import os
import Testing
import FolioKnowledge
@testable import FolioKnowledgeApple

@Suite struct OCRProviderContractTests {
  @Test func partialOverlayNeverErasesAnUnlocatedUniqueWord() throws {
    let original = try structureTablePDF()
    let document = try #require(PDFDocument(data: original))
    let page = try #require(document.page(at: 0))
    let control = WikiPDFBounds(x: 0.1, y: 0.1, width: 0.2, height: 0.1)
    let mystery = WikiPDFBounds(x: 0.4, y: 0.1, width: 0.3, height: 0.1)
    let line = WikiPDFBounds(x: 0.1, y: 0.1, width: 0.6, height: 0.1)
    let native = [WikiPDFTextRegion(text: "CONTROL", bounds: control)]
    let incomplete = ContractOCRProvider(identifier: "contract-overlay.v1", observations: [
      .init(text: "CONTROL mystery", bounds: line, words: [.init(utf8Range: 0..<7, bounds: control)])
    ])
    // The suffix exists in the transcript even though its location is missing.
    // Removing CONTROL must fail rather than silently deleting mystery too.
    #expect(throws: WikiError.unavailable("OCR 단어의 위치가 불완전하여 중복을 안전하게 구분할 수 없습니다.")) {
      try WikiPDFOCR.recognize(page, excluding: native, using: incomplete)
    }
    let unfiltered = try WikiPDFOCR.recognize(page, using: incomplete)
    #expect(unfiltered.map(\.text) == ["CONTROL mystery"])

    let complete = ContractOCRProvider(identifier: "contract-overlay.v1", observations: [
      .init(text: "CONTROL mystery", bounds: line, words: [
        .init(utf8Range: 0..<7, bounds: control), .init(utf8Range: 8..<15, bounds: mystery)
      ])
    ])
    let retained = try WikiPDFOCR.recognize(page, excluding: native, using: complete)
    #expect(retained.map(\.text) == ["mystery"])
    let optionalRaster = try WikiPDFOCR.rasterize(page, in: page.bounds(for: .cropBox))
    let raster = try #require(optionalRaster)
    let expected = try #require(raster.sourceBounds(CGRect(x: mystery.x, y: mystery.y,
      width: mystery.width, height: mystery.height)))
    #expect(retained.first?.bounds == expected)
  }

  @Test(arguments: ["changed", "reserved", "empty"])
  func invalidOrChangedProfileStopsBeforeRecognition(kind: String) throws {
    let identifier: String
    switch kind {
    case "reserved": identifier = "apple-vision-r3.ko-en.crop2200.v1"
    case "empty": identifier = ""
    default: identifier = "contract-model.v1"
    }
    let provider = ContractOCRProvider(identifier: identifier)
    let profile = WikiPDFOCRProfile(provider: provider)
    if kind == "changed" { provider.changeIdentifier(to: "contract-model.v2") }
    let original = try structureTablePDF()
    let expected: WikiError = kind == "changed"
      ? .unavailable("OCR 공급자의 버전이 변경됐습니다.")
      : .invalidSource("OCR 공급자의 고정 식별자가 올바르지 않습니다.")
    #expect(throws: expected) {
      try WikiPDFExtractor.forEachKnowledgePage(original, ocr: profile) { _ in
        Issue.record("An invalid OCR profile must not publish a page.")
      }
    }
    #expect(provider.calls == 0)
  }

  @Test func unknownStoredProducerDoesNotUseTheSelectedRecognizer() async throws {
    let provider = ContractOCRProvider(identifier: "contract-selected.v1")
    let fixture = try KnowledgeFixture(pdfOCRProvider: provider); defer { fixture.remove() }
    let original = try structureTablePDF()
    let sourceURL = fixture.root.appendingPathComponent("attachments/tables.pdf")
    try original.write(to: sourceURL)
    try fixture.write("---\nid: tables\n---\n# Tables\n[Original](../attachments/tables.pdf)\n", path: "notes/tables.md")
    let inventory = try await fixture.workspace.knowledgeInventory()
    let source = try #require(inventory.sources.first { $0.kind == .pdf })
    let evidence = WikiKnowledgeEvidence(id: "unsupported-ocr-quotation", text: "Unknown",
      source: source, location: .pdf(pageIndex: 0, label: "1",
        range: .init(lowerBound: 0, upperBound: 7, startLine: 1, endLine: 1),
        pageSHA256: SourceDigest.sha256("Unknown"),
        bounds: [.init(x: 0.1, y: 0.1, width: 0.2, height: 0.1)]),
      pdfRegion: .init(kind: .ocrUnreviewed, groupIndex: 0, imageIndex: 0, producer: "unregistered-ocr.v1"))
    let expected = WikiError.unavailable("이 인용을 읽는 OCR을 사용할 수 없습니다.")
    await #expect(throws: expected) { try await fixture.workspace.readKnowledgeEvidence(evidence) }
    await #expect(throws: expected) { try await fixture.workspace.previewKnowledgePDF(evidence) }
    #expect(provider.calls == 0)
    #expect(try Data(contentsOf: sourceURL) == original)
    await fixture.workspace.close()
  }
}

/// Test-only observations exercise the adapter's authority boundaries without
/// loading an OCR engine. Locked state permits deliberate model-ID changes.
private final class ContractOCRProvider: WikiPDFOCRProvider {
  private struct State {
    var identifier: String
    var calls = 0
  }
  private let state: OSAllocatedUnfairLock<State>
  private let observations: [WikiPDFOCRObservation]

  init(identifier: String, observations: [WikiPDFOCRObservation] = []) {
    state = OSAllocatedUnfairLock(initialState: State(identifier: identifier))
    self.observations = observations
  }

  var identifier: String { state.withLock { $0.identifier } }
  var calls: Int { state.withLock { $0.calls } }
  func changeIdentifier(to identifier: String) { state.withLock { $0.identifier = identifier } }
  func recognize(_ image: CGImage) throws -> [WikiPDFOCRObservation] {
    state.withLock { $0.calls += 1 }
    return observations
  }
}

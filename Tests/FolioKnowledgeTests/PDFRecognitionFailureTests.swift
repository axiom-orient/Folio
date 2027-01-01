import Foundation
import Testing
import FolioKnowledge
@testable import FolioKnowledgeApple

@Suite struct PDFRecognitionFailureTests {
  @Test func capturedOCRQuotationKeepsItsExactTextBoundsAndIdentity() async throws {
    // Captured from automatic revision-3 OCR on 2026-11-29, before the error-classification fix.
    // Only the synthetic workspace/source binding changes per fixture run.
    struct Quotation: Decodable {
      let text: String
      let location: WikiKnowledgeLocation
      let pdfRegion: WikiPDFEvidenceRegion
    }
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let original = try structureTablePDF()
    let sourceURL = fixture.root.appendingPathComponent("attachments/tables.pdf")
    try original.write(to: sourceURL)
    try fixture.write("---\nid: tables\n---\n# Tables\n[Original](../attachments/tables.pdf)\n", path: "notes/tables.md")
    let url = try #require(Bundle.module.url(forResource: "LegacyAutoOCRQuotation", withExtension: "json", subdirectory: "Fixtures"))
    let old = try JSONDecoder().decode(Quotation.self, from: Data(contentsOf: url))
    let inventory = try await fixture.workspace.knowledgeInventory()
    let source = try #require(inventory.sources.first { $0.kind == .pdf })
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    var identity = Data(source.indexRevision.utf8)
    identity.append(try encoder.encode(old.location))
    identity.append(try encoder.encode(old.pdfRegion))
    identity.append(contentsOf: old.text.utf8)
    let legacy = WikiKnowledgeEvidence(id: SourceDigest.sha256(identity), text: old.text,
      source: source, location: old.location, pdfRegion: old.pdfRegion)
    let material = try await fixture.workspace.knowledgeBlocks(for: source)
    let current = try #require(material.evidence.first {
      $0.pdfRegion == old.pdfRegion && $0.text == old.text
    })
    if current.location == legacy.location {
      #expect(try await fixture.workspace.readKnowledgeEvidence(legacy) == old.text)
      #expect(try await fixture.workspace.previewKnowledgePDF(legacy).bounds == {
        guard case .pdf(_, _, _, _, let bounds) = old.location else { return [] }
        return bounds
      }())
    } else {
      await #expect(throws: WikiError.changedSource) { try await fixture.workspace.readKnowledgeEvidence(legacy) }
      await #expect(throws: WikiError.changedSource) { try await fixture.workspace.previewKnowledgePDF(legacy) }
    }
    #expect(try await fixture.workspace.readKnowledgeEvidence(current) == old.text)
    let preview = try await fixture.workspace.previewKnowledgePDF(current)
    guard case .pdf(let index, _, _, _, let bounds) = current.location else { Issue.record("Expected PDF"); return }
    #expect(preview.data == original && preview.pageIndex == index && preview.bounds == bounds && preview.usesOCR)
    #expect(try Data(contentsOf: sourceURL) == original)
    await fixture.workspace.close()
  }

  @Test(arguments: [0, 1], [false, true])
  func unavailableImageOnlyBlocksThatTargetAndPreservesExecutionErrors(failedIndex: Int, emptyResult: Bool) throws {
    let original = try structureTablePDF()
    let cause = NSError(domain: "Folio.OCR.FailureFixture", code: 13)
    var calls = 0
    var pages: [WikiPDFKnowledgePage] = []
    try WikiPDFExtractor.forEachKnowledgePage(original, recognize: { _, area, _ in
      try #require(area != nil)
      let index = calls; calls += 1
      if index == failedIndex {
        if emptyResult { return [] }
        throw cause
      }
      return [.init(text: "Recognized other image", bounds: .init(x: 0.1, y: 0.2, width: 0.4, height: 0.1))]
    }) { pages.append($0) }
    let page = try #require(pages.first)
    #expect(calls == 2 && page.recognitionFailed == !emptyResult)
    let failure = try #require(page.recognitionIssues.first)
    #expect(page.recognitionIssues.count == 1 && failure.imageIndex == failedIndex)
    if emptyResult { #expect(failure.error == nil) }
    else { #expect((failure.error as NSError?) === cause) }
    let failed = WikiPDFEvidenceRegion(kind: .ocrUnreviewed, groupIndex: 0, imageIndex: failedIndex)
    #expect(throws: WikiError.unavailable("PDF의 글자를 인식하지 못해 이 근거를 확인할 수 없습니다.")) {
      try page.representation(for: failed)
    }
    let other = try #require(page.regions.first { $0.identity.kind == .ocrUnreviewed })
    #expect(try page.representation(for: other.identity) == other.page)
    #expect(try page.representation(for: nil) == page.native)
    // No execution failure accounts for a different/missing identity.
    let mismatched = WikiPDFEvidenceRegion(kind: .ocrUnreviewed, groupIndex: 1, imageIndex: 1 - failedIndex)
    #expect(throws: WikiError.changedSource) { try page.representation(for: mismatched) }
  }

  @Test func scannedPageExecutionFailureAndCancellationStayDistinctFromMissingText() throws {
    let original = try makeScannedNotebook()
    let cause = NSError(domain: "Folio.OCR.FailureFixture", code: 13)
    var calls = 0
    var pages: [WikiPDFKnowledgePage] = []
    try WikiPDFExtractor.forEachKnowledgePage(original, pageIndices: [1], recognize: { _, area, _ in
      #expect(area == nil)
      calls += 1
      throw cause
    }) { pages.append($0) }
    let page = try #require(pages.first)
    #expect(calls == 1 && page.recognitionFailed && !page.includesNative)
    #expect(page.recognitionIssues.first?.imageIndex == nil)
    let region = WikiPDFEvidenceRegion(kind: .ocrUnreviewed, groupIndex: 0)
    #expect(throws: WikiError.unavailable("PDF의 글자를 인식하지 못해 이 근거를 확인할 수 없습니다.")) {
      try page.representation(for: region)
    }
    #expect(throws: CancellationError.self) {
      try WikiPDFExtractor.forEachKnowledgePage(original, pageIndices: [1], recognize: { _, _, _ in
        throw CancellationError()
      }) { _ in Issue.record("Cancelled extraction must not publish a page.") }
    }
    var empty: [WikiPDFKnowledgePage] = []
    try WikiPDFExtractor.forEachKnowledgePage(original, pageIndices: [1], recognize: { _, _, _ in [] }) { empty.append($0) }
    let unreadable = try #require(empty.first)
    #expect(!unreadable.recognitionFailed)
    #expect(unreadable.recognitionIssues.count == 1 && unreadable.recognitionIssues.first?.error == nil)
    #expect(throws: WikiError.unavailable("PDF의 글자를 인식하지 못해 이 근거를 확인할 수 없습니다.")) {
      try unreadable.representation(for: region)
    }
  }

  @Test(arguments: [false, true])
  func cancellationDuringANativeFailureDoesNotPublishPartialExtraction(scanned: Bool) async throws {
    let original = try scanned ? makeScannedNotebook() : structureTablePDF()
    let task = Task {
      try WikiPDFExtractor.forEachKnowledgePage(original, pageIndices: scanned ? [1] : [0],
        mixedImageIndices: scanned ? nil : [0: [1]], recognize: { _, _, _ in
          withUnsafeCurrentTask { $0?.cancel() }
          throw NSError(domain: "Folio.OCR.FailureFixture", code: 13)
        }) { _ in Issue.record("Cancellation must win over an execution failure before publication.") }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }
}

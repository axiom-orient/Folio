import CoreGraphics
import FolioOCR
import Foundation
import Testing
@testable import FolioKnowledgeApple

@Suite struct PDFTableReviewTests {
  @Test func ruledRegionFindsGridAndDoesNotJoinParallelRulesWithoutIntersections() throws {
    let width = 240, height = 200
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(gray: 0, alpha: 1)
    for y in [24, 44, 64, 84] {
      context.fill(CGRect(x: 30, y: y, width: 90, height: 2))
    }
    for x in [30, 74, 118] {
      context.fill(CGRect(x: x, y: 24, width: 2, height: 62))
    }
    for y in [116, 128, 140, 152] {
      context.fill(CGRect(x: 153, y: y, width: 60, height: 2))
    }
    let image = try #require(context.makeImage())
    let candidates = try WikiPDFRuledTableRegions.candidates(in: image)
    let grid = try #require(candidates.first)
    #expect(candidates.count == 1)
    #expect(grid.contains(CGPoint(x: 75, y: height - 55)))
    #expect(grid.maxX < 145)
  }

  @Test func comparingCellReadingsKeepsDigitsSignsAndUnitsAndRequiresLocation() {
    #expect(WikiWorkspace.tableComparisonText("215m / 200원") == WikiWorkspace.tableComparisonText("215m/200원"))
    #expect(WikiWorkspace.tableComparisonText("4,000원") != WikiWorkspace.tableComparisonText("4,500원"))
    #expect(WikiWorkspace.tableComparisonText("−43m") != WikiWorkspace.tableComparisonText("43m"))
    #expect(WikiWorkspace.tableComparisonText("43m") != WikiWorkspace.tableComparisonText("43초"))

    let cell = WikiPDFBounds(x: 0.60, y: 0.10, width: 0.10, height: 0.07)
    #expect(WikiWorkspace.box(.init(x: 0.62, y: 0.12, width: 0.05, height: 0.02), isInside: cell))
    #expect(!WikiWorkspace.box(.init(x: 0.68, y: 0.12, width: 0.05, height: 0.02), isInside: cell))
    #expect(!WikiWorkspace.box(.init(x: 0.62, y: 0.21, width: 0.05, height: 0.02), isInside: cell))
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["FOLIO_KOREAN_TABLE_PDF"] != nil))
  func icheonFareCellsReopenTheSameOriginal() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["FOLIO_KOREAN_TABLE_PDF"])
    let original = try Data(contentsOf: URL(fileURLWithPath: path))
    let fixture = try KnowledgeFixture(pdfOCRProvider: FolioPaddleOCR())
    defer { fixture.remove() }
    try original.write(to: fixture.root.appendingPathComponent("attachments/icheon.pdf"))
    try fixture.write("---\nid: icheon\n---\n# 이천소식\n[원문](../attachments/icheon.pdf)\n", path: "notes/icheon.md")
    let sources = try await fixture.workspace.knowledgeSuggestionSources(documentID: "icheon")
    let source = try #require(sources.first { $0.kind == .pdf })
    #expect(try await fixture.workspace.knowledgePDFPageCount(for: source) == 4)

    let result = try await fixture.workspace.inspectKnowledgePDFTables(for: source, pageIndex: 3)
    print("TABLE_OBSERVED", result.tables.map { table in
      table.rows.map { $0.cells.map { [$0.text, $0.evidence?.text ?? "unmatched"] } }
    }, "partial", result.incomplete)
    let row = try #require(result.tables.flatMap(\.rows).first { $0.cells.map(\.text) == ["4,000원", "4,500원"] })
    let previous = try #require(row.cells.first?.evidence)
    let adjusted = try #require(row.cells.last?.evidence)
    #expect(previous.id != adjusted.id)
    #expect(row.cells.map(\.columns) == [0...0, 1...1])
    #expect(row.cells[0].bounds.x < row.cells[1].bounds.x)
    let reread = try await fixture.workspace.readKnowledgeEvidence([previous, adjusted])
    #expect(reread == ["4,000원", "4,500원"])
    let preview = try await fixture.workspace.previewKnowledgePDF(adjusted)
    #expect(preview.pageIndex == 3 && preview.data == original && preview.usesOCR)
    #expect(preview.bounds.allSatisfy { WikiWorkspace.box($0, isInside: row.cells[1].bounds) })
    let unconfirmedPreview = try await fixture.workspace.previewKnowledgeTableArea(for: source, pageIndex: 3,
      bounds: [row.cells[0].bounds])
    #expect(unconfirmedPreview.pageIndex == 3 && unconfirmedPreview.bounds == [row.cells[0].bounds])
    let statement = WikiKnowledgeAssertionText(text: "기본요금 조정안은 4,000원에서 4,500원으로 바뀐다.",
      citations: [previous, adjusted].map { .init(evidenceID: $0.id, quote: $0.text) }, origin: .interpretation)
    let assertion = WikiKnowledgeAssertion(id: UUID().uuidString.lowercased(), statement: statement,
      evidence: [previous, adjusted].map { .init(evidence: $0) })
    let plan = try await fixture.workspace.prepareKnowledgeAssertion(assertion, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeAssertion(plan)
    let saved = try await fixture.workspace.readKnowledgeAssertion(id: assertion.id)
    #expect(saved.assertion.allEvidence.map(\.id) == [previous.id, adjusted.id])
    #expect(saved.assertion.statement.origin == .interpretation)
    #expect(try Data(contentsOf: fixture.root.appendingPathComponent("attachments/icheon.pdf")) == original)
    await fixture.workspace.close()
  }
}

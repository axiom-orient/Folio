import CoreGraphics
import CoreText
import FolioKnowledge
import FolioKnowledgeApple
import Foundation
import Testing

@Suite(.serialized)
struct KnowledgePDFStructureTests {
  @Test func nativeStructureReadsOnlyTheSelectedTableImageAndKeepsTheOriginalCitation() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let original = try structureTablePDF()
    let sourceURL = fixture.root.appendingPathComponent("attachments/tables.pdf")
    try original.write(to: sourceURL)
    let note = "---\nid: tables\n---\n# Measurement tables\n[Original](../attachments/tables.pdf)\n"
    try fixture.write(note, path: "notes/tables.md")
    let inventory = try await fixture.workspace.knowledgeInventory()
    let source = try #require(inventory.sources.first { $0.kind == .pdf })
    let material = try await fixture.workspace.knowledgeBlocks(for: source)
    let focus = try #require(material.evidence.first {
      $0.pdfRegion?.imageIndex != nil && $0.text.localizedCaseInsensitiveContains("Copper")
    })

    let structure = try await fixture.workspace.knowledgePDFStructure(focus)
    #expect(structure.focus == focus)
    #expect(structure.pageIndex == 0 && structure.extraction == .ocrUnreviewed)
    #expect(structure.complete)
    #expect(abs(structure.scopeBounds.x - 48.0 / 612) < 0.002)
    #expect(abs(structure.scopeBounds.y - 430.0 / 792) < 0.002)
    #expect(abs(structure.scopeBounds.width - 516.0 / 612) < 0.002)
    #expect(abs(structure.scopeBounds.height - 258.0 / 792) < 0.002)
    let table = try #require(structure.tables.first)
    #expect(structure.tables.count == 1 && table.rowCount == 3 && table.columnCount == 3)
    let value = try #require(table.cells.first { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == "42" })
    #expect(value.rowRange == (1...1) && value.columnRange == (1...1))
    #expect(table.cells.count == 9)
    #expect(!table.cells.contains { $0.text.contains("999") || $0.text.contains("OutsideOnly") })
    for cell in table.cells {
      #expect(cell.bounds.isNormalized)
      #expect(cell.bounds.x >= structure.scopeBounds.x - 1e-12)
      #expect(cell.bounds.y >= structure.scopeBounds.y - 1e-12)
      #expect(cell.bounds.x + cell.bounds.width <= structure.scopeBounds.x + structure.scopeBounds.width + 1e-12)
      #expect(cell.bounds.y + cell.bounds.height <= structure.scopeBounds.y + structure.scopeBounds.height + 1e-12)
    }
    let reopened = try await fixture.workspace.previewKnowledgePDF(structure.focus)
    #expect(reopened.pageIndex == 0 && reopened.data == original)
    // Ordinary text-layer citations have bounds without a specialized pdfRegion.
    // Recognizing that quotation must not expand to the tables below it.
    let nativeFocus = try #require(material.evidence.first { $0.pdfRegion == nil })
    let nativePreview = try await fixture.workspace.previewKnowledgePDF(nativeFocus)
    #expect(!nativePreview.bounds.isEmpty)
    let nativeStructure = try await fixture.workspace.knowledgePDFStructure(nativeFocus)
    #expect(nativeStructure.scopeBounds.y > 0.9 && nativeStructure.scopeBounds.height < 0.1)
    #expect(nativeStructure.tables.isEmpty)
    #expect(try Data(contentsOf: sourceURL) == original)
    #expect(try Data(contentsOf: fixture.root.appendingPathComponent("notes/tables.md")) == Data(note.utf8))
    await fixture.workspace.close()
  }

  @Test func structureRejectsForgedOrChangedEvidenceBeforeRecognition() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let sourceURL = fixture.root.appendingPathComponent("attachments/tables.pdf")
    try structureTablePDF().write(to: sourceURL)
    try fixture.write("---\nid: tables\n---\n# Tables\n[Original](../attachments/tables.pdf)\n", path: "notes/tables.md")
    let inventory = try await fixture.workspace.knowledgeInventory()
    let source = try #require(inventory.sources.first { $0.kind == .pdf })
    let material = try await fixture.workspace.knowledgeBlocks(for: source)
    let focus = try #require(material.evidence.first { $0.pdfRegion?.imageIndex != nil })
    let forged = WikiKnowledgeEvidence(id: focus.id, text: focus.text + " forged", source: focus.source,
      location: focus.location, pdfRegion: focus.pdfRegion)
    await #expect(throws: WikiError.changedSource) { try await fixture.workspace.knowledgePDFStructure(forged) }
    try Data("changed original".utf8).write(to: sourceURL)
    await #expect(throws: WikiError.changedSource) { try await fixture.workspace.knowledgePDFStructure(focus) }
    await fixture.workspace.close()
  }
}

/// Uses the same CoreGraphics/CoreText PDF construction as the existing PDF evidence fixtures.
func structureTablePDF() throws -> Data {
  func tableImage(_ entries: [[String]]) throws -> CGImage {
    let image = try #require(CGContext(data: nil, width: 1_200, height: 600, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    image.setFillColor(gray: 1, alpha: 1); image.fill(CGRect(x: 0, y: 0, width: 1_200, height: 600))
    image.setStrokeColor(gray: 0, alpha: 1); image.setLineWidth(4)
    for x in stride(from: 0, through: 1_200, by: 400) {
      image.move(to: CGPoint(x: CGFloat(x), y: 0)); image.addLine(to: CGPoint(x: CGFloat(x), y: 600))
    }
    for y in stride(from: 0, through: 600, by: 200) {
      image.move(to: CGPoint(x: 0, y: CGFloat(y))); image.addLine(to: CGPoint(x: 1_200, y: CGFloat(y)))
    }
    image.strokePath()
    let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
    for (row, values) in entries.enumerated() {
      for (column, text) in values.enumerated() {
        image.textMatrix = .identity
        image.textPosition = CGPoint(x: CGFloat(24 + column * 400), y: CGFloat(480 - row * 200))
        let line = NSAttributedString(string: text, attributes: [
          NSAttributedString.Key(kCTFontAttributeName as String): font,
          NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ])
        CTLineDraw(CTLineCreateWithAttributedString(line as CFAttributedString), image)
      }
    }
    return try #require(image.makeImage())
  }
  let selected = try tableImage([["Material", "Value", "Unit"], ["Copper", "42", "W/(m K)"], ["Silver", "65", "W/(m K)"]])
  let outside = try tableImage([["Material", "Value", "Unit"], ["OutsideOnly", "999", "W/(m K)"], ["Other", "88", "W/(m K)"]])
  let bytes = NSMutableData()
  let consumer = try #require(CGDataConsumer(data: bytes))
  var media = CGRect(x: 0, y: 0, width: 612, height: 792)
  let pdf = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
  pdf.beginPDFPage(nil)
  pdf.textPosition = CGPoint(x: 48, y: 740)
  let heading = NSAttributedString(string: "Measurement tables", attributes: [
    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 48, nil)
  ])
  CTLineDraw(CTLineCreateWithAttributedString(heading as CFAttributedString), pdf)
  pdf.draw(selected, in: CGRect(x: 48, y: 430, width: 516, height: 258))
  pdf.draw(outside, in: CGRect(x: 48, y: 110, width: 516, height: 258))
  pdf.endPDFPage(); pdf.closePDF()
  return bytes as Data
}

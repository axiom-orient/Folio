import CoreGraphics
import FolioKnowledge
import Foundation
import PDFKit
import Vision

/// A page-local transcription and its independently checked citations.
public struct WikiKnowledgePDFTablePage: Sendable {
  public let label: String
  public let tables: [Table]
  public let incomplete: Bool

  public struct Table: Sendable, Identifiable {
    public let id: Int
    public let rows: [Row]
  }

  public struct Row: Sendable, Identifiable {
    public let id: Int
    public let cells: [Cell]
  }

  public struct Cell: Sendable, Identifiable {
    public var id: String { "\(rows.lowerBound):\(columns.lowerBound)" }
    public let rows: ClosedRange<Int>
    public let columns: ClosedRange<Int>
    public let text: String
    public let bounds: WikiPDFBounds
    /// Present only when the page OCR and structure recognizer agree at this location.
    public let evidence: WikiKnowledgeEvidence?
  }
}

extension WikiWorkspace {
  public func knowledgePDFPageCount(for source: WikiKnowledgeSource) throws -> Int {
    guard source.kind == .pdf else { throw WikiError.invalidSource("PDF 원본을 선택해 주세요.") }
    let (_, bytes) = try knowledgeCurrentSource(source)
    return try WikiPDFExtractor.pageCount(bytes)
  }

  /// Detects ruled table candidates on the requested page. This is an explicit
  /// review action and never changes the OCR used to read saved citations.
  public func inspectKnowledgePDFTables(for source: WikiKnowledgeSource, pageIndex: Int) async throws
    -> WikiKnowledgePDFTablePage {
    guard #available(iOS 26, macOS 26, *) else {
      throw WikiError.unavailable("PDF 표 인식은 iOS 26, iPadOS 26 또는 macOS 26 이상에서 사용할 수 있습니다.")
    }
    guard source.kind == .pdf else { throw WikiError.invalidSource("PDF 원본을 선택해 주세요.") }
    let (_, bytes) = try knowledgeCurrentSource(source)
    guard let document = PDFDocument(data: bytes), (0..<document.pageCount).contains(pageIndex),
      let original = document.page(at: pageIndex),
      let raster = try WikiPDFOCR.rasterize(original, in: original.bounds(for: .cropBox)) else {
      throw WikiError.invalidSource("이 PDF 페이지를 읽을 수 없습니다.")
    }
    let candidates = try WikiPDFRuledTableRegions.candidates(in: raster.image)
    let label = original.label ?? String(pageIndex + 1)
    guard !candidates.isEmpty else { return .init(label: label, tables: [], incomplete: false) }

    var material: WikiPDFKnowledgePage?
    try WikiPDFExtractor.forEachKnowledgePage(bytes, pageIndices: [pageIndex], ocr: pdfOCRProfile) {
      material = $0
    }
    guard let material else { throw WikiError.changedSource }
    let areas = candidates.prefix(8).compactMap { crop in
      Self.tableSourceBounds(.init(x: 0, y: 0, width: 1, height: 1), crop: crop, raster: raster)
    }
    let anchors = try tableAnchors(source: source, page: material, in: areas)
    var incomplete = material.recognitionFailed || material.imageScanIncomplete
    var tables: [WikiKnowledgePDFTablePage.Table] = []
    for crop in candidates.prefix(8) {
      try Task.checkCancellation()
      guard let patch = raster.image.cropping(to: crop),
        let area = Self.tableSourceBounds(.init(x: 0, y: 0, width: 1, height: 1), crop: crop, raster: raster),
        anchors.contains(where: { anchor in anchor.boxes.contains { Self.box($0, isInside: area) } }) else { continue }
      var request = RecognizeDocumentsRequest(.revision1)
      request.textRecognitionOptions.recognitionLanguages = [.init(identifier: "ko"), .init(identifier: "en")]
      request.textRecognitionOptions.automaticallyDetectLanguage = false
      request.textRecognitionOptions.useLanguageCorrection = false

      let observations: [DocumentObservation]
      do { observations = try await request.perform(on: patch) }
      catch {
        try Task.checkCancellation()
        incomplete = true
        continue
      }
      for table in observations.flatMap({ $0.document.tables }) {
        if tables.count >= 32 { incomplete = true; break }
        if let resolved = try Self.reviewTable(table, crop: crop, raster: raster, anchors: anchors, id: tables.count) {
          tables.append(resolved)
        }
      }
    }
    try Task.checkCancellation()
    _ = try knowledgeCurrentSource(source)
    try pdfOCRProfile.validate()
    return .init(label: label, tables: tables, incomplete: incomplete || candidates.count > 8)
  }

  public func previewKnowledgeTableArea(for source: WikiKnowledgeSource, pageIndex: Int, bounds: [WikiPDFBounds])
    throws -> WikiKnowledgePDFPreview {
    guard source.kind == .pdf, !bounds.isEmpty, bounds.count <= 64, bounds.allSatisfy(\.isNormalized) else {
      throw WikiError.invalidSource("확인할 표의 위치가 올바르지 않습니다.")
    }
    let (_, bytes) = try knowledgeCurrentSource(source)
    guard let document = PDFDocument(data: bytes), (0..<document.pageCount).contains(pageIndex),
      let page = document.page(at: pageIndex) else { throw WikiError.changedSource }
    return .init(data: bytes, pageIndex: pageIndex, label: page.label ?? String(pageIndex + 1), bounds: bounds, usesOCR: true)
  }

  private struct TableAnchor {
    let evidence: WikiKnowledgeEvidence
    let boxes: [WikiPDFBounds]
  }

  private func tableAnchors(source: WikiKnowledgeSource, page: WikiPDFKnowledgePage, in areas: [WikiPDFBounds]) throws
    -> [TableAnchor] {
    let blocks = try knowledgePageBlocks(page, source: source)
    var anchors: [TableAnchor] = []
    var seen = Set<String>()
    for block in blocks {
      try Task.checkCancellation()
      guard case .pdf(_, _, let range, _, let blockBounds) = block.location,
        blockBounds.contains(where: { box in areas.contains { Self.box(box, isInside: $0) } }) else { continue }
      let representation = try page.representation(for: block.pdfRegion)
      // Preserve ranges from the normal citation producer. A Vision crop
      // supplies a cell boundary, never a substitute for the quoted bytes.
      let quotes = [block.text.trimmingCharacters(in: .whitespacesAndNewlines)] + representation.regions.compactMap { region in
        guard let bytes = region.byteRange, bytes.overlaps(range.lowerBound..<range.upperBound) else { return nil }
        return region.text.trimmingCharacters(in: .whitespacesAndNewlines)
      }
      for quote in Set(quotes) where !quote.isEmpty && quote.utf8.count <= 300 {
        guard let evidence = try knowledgeSuggestionQuote(quote, in: block, page: page),
          seen.insert(evidence.id).inserted,
          case .pdf(_, _, _, _, let boxes) = evidence.location, !boxes.isEmpty else { continue }
        anchors.append(.init(evidence: evidence, boxes: boxes))
      }
    }
    return anchors
  }

  @available(iOS 26, macOS 26, *)
  private static func reviewTable(_ input: DocumentObservation.Container.Table, crop: CGRect, raster: WikiPDFOCR.Raster,
    anchors: [TableAnchor], id: Int) throws -> WikiKnowledgePDFTablePage.Table? {
    let rows = input.rows
    guard (2...80).contains(rows.count), (2...24).contains(input.columns.count) else { return nil }
    let byText = Dictionary(grouping: anchors) { tableComparisonText($0.evidence.text) }
    var seen = Set<String>()
    var output: [WikiKnowledgePDFTablePage.Row] = []
    for (index, row) in rows.enumerated() {
      try Task.checkCancellation()
      var cells: [WikiKnowledgePDFTablePage.Cell] = []
      for cell in row {
        let text = cell.content.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let cellKey = "\(cell.rowRange.lowerBound):\(cell.columnRange.lowerBound)"
        guard !text.isEmpty, text.utf8.count <= 300, seen.insert(cellKey).inserted else { continue }
        let region = cell.content.boundingRegion.boundingBox
        guard let box = tableSourceBounds(.init(x: region.origin.x, y: region.origin.y, width: region.width, height: region.height),
          crop: crop, raster: raster) else { continue }
        let matches = byText[tableComparisonText(text), default: []].filter { anchor in
          anchor.boxes.allSatisfy { Self.box($0, isInside: box) }
        }
        let evidence = matches.count == 1 ? matches.first?.evidence : nil
        cells.append(.init(rows: cell.rowRange, columns: cell.columnRange, text: text, bounds: box, evidence: evidence))
      }
      if !cells.isEmpty { output.append(.init(id: index, cells: cells.sorted { $0.columns.lowerBound < $1.columns.lowerBound })) }
    }
    guard output.count > 1, output.contains(where: { $0.cells.count > 1 }) else { return nil }
    // A provider can return intersecting cell boxes for merged/ambiguous cells.
    // Never attach the same citation to more than one logical cell.
    let use = Dictionary(grouping: output.flatMap(\.cells).compactMap(\.evidence), by: \.id)
    let resolved = output.map { row in
      let cells = row.cells.map { cell in
        guard let id = cell.evidence?.id, use[id]?.count ?? 0 > 1 else { return cell }
        return WikiKnowledgePDFTablePage.Cell(rows: cell.rows, columns: cell.columns, text: cell.text, bounds: cell.bounds, evidence: nil)
      }
      return WikiKnowledgePDFTablePage.Row(id: row.id, cells: cells)
    }
    return .init(id: id, rows: resolved)
  }

  static func tableComparisonText(_ text: String) -> Data {
    let scalars = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
    return Data(String(String.UnicodeScalarView(scalars)).utf8)
  }

  static func box(_ evidence: WikiPDFBounds, isInside cell: WikiPDFBounds) -> Bool {
    let first = CGRect(x: evidence.x, y: evidence.y, width: evidence.width, height: evidence.height)
    let second = CGRect(x: cell.x, y: cell.y, width: cell.width, height: cell.height)
    let overlap = first.intersection(second)
    return !overlap.isNull && second.contains(CGPoint(x: first.midX, y: first.midY))
      && overlap.width * overlap.height >= first.width * first.height * 0.7
  }

  private static func tableSourceBounds(_ box: CGRect, crop: CGRect, raster: WikiPDFOCR.Raster) -> WikiPDFBounds? {
    let imageWidth = raster.raster.width, imageHeight = raster.raster.height
    // CGImage.cropping uses top-left pixels. Vision and the raster transform
    // both use bottom-left normalized coordinates.
    return raster.sourceBounds(.init(x: (crop.minX + box.minX * crop.width) / imageWidth,
      y: (imageHeight - crop.maxY + box.minY * crop.height) / imageHeight,
      width: box.width * crop.width / imageWidth, height: box.height * crop.height / imageHeight))
  }
}

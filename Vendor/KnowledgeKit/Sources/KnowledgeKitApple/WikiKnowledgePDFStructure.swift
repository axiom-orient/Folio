import Foundation
import PDFKit
import Vision
import FolioKnowledge

/// A read-only, machine-recognized structure of one currently admitted PDF region.
/// Cell text is not a new quotation or a factual/semantic validation of the focus.
public struct WikiKnowledgePDFStructure: Sendable {
  public struct Cell: Hashable, Sendable {
    public let text: String
    /// Native Vision row and column indices, including merged-cell spans.
    public let rowRange: ClosedRange<Int>
    public let columnRange: ClosedRange<Int>
    public let bounds: WikiPDFBounds
  }

  public struct Table: Sendable {
    public let bounds: WikiPDFBounds
    public let rowCount: Int
    public let columnCount: Int
    /// Each merged cell occurs once; ranges preserve its original span.
    public let cells: [Cell]
  }

  /// Reopen this existing, verified evidence with the ordinary PDF viewer.
  public let focus: WikiKnowledgeEvidence
  public let pageIndex: Int
  public let label: String
  /// Original unrotated crop-box coordinates, normalized exactly like citation bounds.
  public let scopeBounds: WikiPDFBounds
  public let tables: [Table]
  public let producer: String
  public var extraction: WikiPDFPage.Extraction { .ocrUnreviewed }
  /// Processing of this selected region, not whole-document coverage, absence of
  /// tables, correct OCR, header interpretation or mathematical understanding.
  public let complete: Bool
  public let diagnostics: [String]
}

extension WikiWorkspace {
  /// Uses Apple's native document structure recognizer on the selected image or
  /// quotation region, or one original page when the evidence is not localized.
  /// No source, derived index, proposal, approval or operation record is written.
  public func knowledgePDFStructure(_ evidence: WikiKnowledgeEvidence) async throws -> WikiKnowledgePDFStructure {
    try Task.checkCancellation()
    try requireKnowledgeAccess()
    guard #available(iOS 26, macOS 26, *) else {
      throw WikiError.unavailable("PDF 문서 구조 인식은 iOS 26, iPadOS 26 또는 macOS 26 이상에서 사용할 수 있습니다.")
    }
    guard !knowledgePDFStructureInFlight else {
      throw WikiError.unavailable("다른 PDF 문서 구조를 확인하고 있습니다.")
    }
    knowledgePDFStructureInFlight = true
    defer { knowledgePDFStructureInFlight = false }
    let input = try knowledgeStructureInput(evidence)
    let raster = input.raster
    let scope = WikiPDFBounds(x: (raster.area.minX - raster.crop.minX) / raster.crop.width,
      y: (raster.area.minY - raster.crop.minY) / raster.crop.height,
      width: raster.area.width / raster.crop.width, height: raster.area.height / raster.crop.height)
    guard scope.isNormalized else { throw WikiError.changedSource }

    var request = RecognizeDocumentsRequest(.revision1)
    let supported = request.supportedRecognitionLanguages
    let languages = ["ko", "en"].compactMap { code in
      supported.first { $0.languageCode?.identifier == code }
    }
    guard !languages.isEmpty else {
      throw WikiError.unavailable("문서 구조 인식에서 한국어·영어를 사용할 수 없습니다.")
    }
    request.textRecognitionOptions.recognitionLanguages = languages
    request.textRecognitionOptions.automaticallyDetectLanguage = false
    request.textRecognitionOptions.useLanguageCorrection = false
    request.barcodeDetectionOptions.enabled = false
    let observations = try await request.perform(on: raster.image, orientation: .up)
    try Task.checkCancellation()
    // The request suspends. Source/admission authority is checked again before
    // publishing any recognized text; a stale image is not a current result.
    _ = try readKnowledgeEvidence(evidence)

    var tables: [WikiKnowledgePDFStructure.Table] = []
    var complete = !observations.isEmpty
    var invalidCell = false
    var remaining = 1_000 // The existing knowledge reader's bounded evidence batch.
    var truncated = false
    outer: for observation in observations {
      for table in observation.document.tables {
        try Task.checkCancellation()
        guard let bounds = raster.sourceBounds(table.boundingRegion.boundingBox.cgRect) else {
          invalidCell = true
          continue
        }
        let rowCount = table.rows.count, columnCount = table.columns.count
        var seen = Set<WikiKnowledgePDFStructure.Cell>()
        var cells: [WikiKnowledgePDFStructure.Cell] = []
        for row in table.rows {
          for cell in row {
            try Task.checkCancellation()
            guard cell.rowRange.lowerBound >= 0, cell.rowRange.upperBound < rowCount,
              cell.columnRange.lowerBound >= 0, cell.columnRange.upperBound < columnCount,
              let cellBounds = raster.sourceBounds(cell.content.boundingRegion.boundingBox.cgRect) else {
              invalidCell = true
              continue
            }
            let item = WikiKnowledgePDFStructure.Cell(text: cell.content.text.transcript,
              rowRange: cell.rowRange, columnRange: cell.columnRange, bounds: cellBounds)
            guard seen.insert(item).inserted else { continue }
            guard remaining > 0 else {
              truncated = true
              tables.append(.init(bounds: bounds, rowCount: rowCount, columnCount: columnCount, cells: cells))
              break outer
            }
            cells.append(item)
            remaining -= 1
          }
        }
        tables.append(.init(bounds: bounds, rowCount: rowCount, columnCount: columnCount, cells: cells))
      }
    }
    var diagnostics: [String] = []
    if observations.isEmpty { diagnostics.append("선택한 범위의 문서 구조를 인식하지 못했습니다.") }
    if tables.isEmpty { diagnostics.append("선택한 범위에서 표를 인식하지 못했습니다. 표가 없다는 뜻은 아닙니다.") }
    if invalidCell { complete = false; diagnostics.append("일부 표의 범위나 셀을 읽지 못했습니다.") }
    if truncated { complete = false; diagnostics.append("문서 구조는 최대 1,000개 셀까지 표시했습니다. 원문은 잘라내지 않았습니다.") }
    return .init(focus: evidence, pageIndex: input.pageIndex, label: input.label, scopeBounds: scope,
      tables: tables, producer: "apple-vision-documents-r1.ko-en.crop2200.v1." + ProcessInfo.processInfo.operatingSystemVersionString,
      complete: complete, diagnostics: diagnostics)
  }

  /// Keep PDFKit objects and original bytes out of the suspended native request.
  private func knowledgeStructureInput(_ evidence: WikiKnowledgeEvidence) throws
    -> (raster: WikiPDFOCR.Raster, pageIndex: Int, label: String) {
    let preview = try previewKnowledgePDF(evidence)
    guard let document = PDFDocument(data: preview.data),
      let page = document.page(at: preview.pageIndex) else { throw WikiError.changedSource }
    let crop = page.bounds(for: .cropBox)
    let area: CGRect?
    if let imageIndex = evidence.pdfRegion?.imageIndex {
      // The quote may cover one row. Reuse the admitted image identity so the
      // native recognizer sees that table image, never the other page images.
      let scan = try WikiPDFImageRegions.regions(in: page)
      guard scan.regions.indices.contains(imageIndex) else { throw WikiError.changedSource }
      area = scan.regions[imageIndex]
    } else if !preview.bounds.isEmpty {
      guard let first = preview.bounds.first else { throw WikiError.changedSource }
      let union = preview.bounds.dropFirst().reduce(rectangle(first, in: crop)) {
        $0.union(rectangle($1, in: crop))
      }
      area = union
    } else { area = nil }
    guard let raster = try WikiPDFOCR.rasterize(page, in: area) else {
      throw WikiError.unavailable("선택한 PDF 범위의 문서 구조를 읽을 수 없습니다.")
    }
    return (raster, preview.pageIndex, preview.label)
  }

  private func rectangle(_ bounds: WikiPDFBounds, in crop: CGRect) -> CGRect {
    CGRect(x: crop.minX + bounds.x * crop.width, y: crop.minY + bounds.y * crop.height,
      width: bounds.width * crop.width, height: bounds.height * crop.height)
  }
}

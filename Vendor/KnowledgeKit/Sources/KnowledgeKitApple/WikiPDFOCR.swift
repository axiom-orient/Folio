import CoreGraphics
import Foundation
import PDFKit
import Vision
import FolioKnowledge

/// Recognizes a single admitted page. The raster and Vision results are local
/// to this operation, and the page is never changed.
enum WikiPDFOCR {
  static let identifier = "apple-vision-r3.ko-en.crop2200.v1"
  static let regionalIdentifier = "apple-vision-r3.ko-en.image-region.v1"
  private static let maximumEdge: CGFloat = 2_200
  private static let maximumScale: CGFloat = 3

  /// Regions are positioned in the original, unrotated PDF crop box.
  /// The caller assigns byte ranges once it has assembled the transcript.
  static func recognize(_ page: PDFPage, in imageRegion: CGRect? = nil,
    excluding existingText: [WikiPDFTextRegion] = [], using provider: (any WikiPDFOCRProvider)? = nil
  ) throws -> [WikiPDFTextRegion] {
    // CGPDFPage's legacy drawing transform can center a small page without
    // enlarging it. New providers use the explicit fit transform; legacy Apple
    // quotations retain their original raster and exact inverse calculation.
    let area = imageRegion ?? (provider == nil ? nil : page.bounds(for: .cropBox))
    guard let raster = try rasterize(page, in: area) else { return [] }
    if let provider {
      return try providerRegions(provider.recognize(raster.image),
        raster: raster, existingText: existingText)
    }

    let request = VNRecognizeTextRequest()
    request.revision = VNRecognizeTextRequestRevision3
    request.recognitionLevel = .accurate
    let supported = try request.supportedRecognitionLanguages()
    let languages = [["ko-KR", "ko"], ["en-US", "en"]].compactMap { preferred in
      preferred.first(where: supported.contains)
    }
    guard !languages.isEmpty else { throw WikiError.unavailable("PDF 인식에서 한국어·영어를 사용할 수 없습니다.") }
    request.recognitionLanguages = languages
    // Preserve what the recognizer saw, including unfamiliar labels and digits.
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: raster.image, orientation: .up, options: [:]).perform([request])
    try Task.checkCancellation()

    guard let results = request.results else { throw WikiError.unavailable("PDF의 글자를 인식하지 못했습니다.") }
    let observations = results.filter { isFiniteRectangle($0.boundingBox) }
      .sorted { left, right in
        let lhs = left.boundingBox, rhs = right.boundingBox
        return lhs.maxY == rhs.maxY ? lhs.minX < rhs.minX : lhs.maxY > rhs.maxY
      }
    let sourceBounds: (CGRect) -> WikiPDFBounds? = { raster.sourceBounds($0) }

    return try observations.flatMap { observation -> [WikiPDFTextRegion] in
      try Task.checkCancellation()
      guard let candidate = observation.topCandidates(1).first, candidate.confidence > 0,
        !candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let bounds = sourceBounds(observation.boundingBox) else { return [] }
      return try uniqueText(candidate, bounds: bounds, existingText: existingText, sourceBounds: sourceBounds)
    }
  }

  /// Preserve the provider's transcript, mapping actual line/word rectangles
  /// through the same original-PDF transform as legacy Vision quotations.
  private static func providerRegions(_ input: [WikiPDFOCRObservation], raster: Raster,
    existingText: [WikiPDFTextRegion]) throws -> [WikiPDFTextRegion] {
    guard input.allSatisfy({ $0.bounds.isNormalized }) else {
      throw WikiError.unavailable("OCR 공급자가 올바른 위치를 반환하지 않았습니다.")
    }
    return try input.sorted {
      if $0.bounds.y + $0.bounds.height != $1.bounds.y + $1.bounds.height {
        return $0.bounds.y + $0.bounds.height > $1.bounds.y + $1.bounds.height
      }
      if $0.bounds.x != $1.bounds.x { return $0.bounds.x < $1.bounds.x }
      if $0.bounds.width != $1.bounds.width { return $0.bounds.width < $1.bounds.width }
      if $0.bounds.height != $1.bounds.height { return $0.bounds.height < $1.bounds.height }
      return $0.text.utf8.lexicographicallyPrecedes($1.text.utf8)
    }.flatMap { observation -> [WikiPDFTextRegion] in
      try Task.checkCancellation()
      guard observation.bounds.isNormalized, let bounds = raster.sourceBounds(rectangle(observation.bounds)),
        !observation.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw WikiError.unavailable("OCR 공급자가 올바른 문자열·위치를 반환하지 않았습니다.")
      }
      let bytes = Data(observation.text.utf8)
      var previous = 0
      for word in observation.words {
        guard word.utf8Range.lowerBound >= previous, word.utf8Range.upperBound > word.utf8Range.lowerBound,
          word.utf8Range.upperBound <= bytes.count, word.bounds.isNormalized,
          String(data: bytes.subdata(in: word.utf8Range), encoding: .utf8) != nil else {
          throw WikiError.unavailable("OCR 단어의 문자열·위치를 확인할 수 없습니다.")
        }
        previous = word.utf8Range.upperBound
      }
      let whole = WikiPDFTextRegion(text: observation.text, bounds: bounds,
        recognitionConfidence: observation.recognitionConfidence)
      let nearby = existingText.filter { overlaps(bounds, $0.bounds) }
      if nearby.isEmpty { return [whole] }
      if nearby.contains(where: { comparable($0.text) == comparable(observation.text) }) { return [] }

      // Partial overlay suppression requires locations for all non-whitespace
      // text. Incomplete word metadata must never erase an unlocated suffix.
      var covered = 0
      var completeWords = !observation.words.isEmpty
      for word in observation.words {
        let gap = String(data: bytes.subdata(in: covered..<word.utf8Range.lowerBound), encoding: .utf8)
        if gap?.allSatisfy(\.isWhitespace) != true { completeWords = false }
        covered = word.utf8Range.upperBound
      }
      if String(data: bytes.subdata(in: covered..<bytes.count), encoding: .utf8)?.allSatisfy(\.isWhitespace) != true {
        completeWords = false
      }

      var retained: [WikiPDFTextRegion] = []
      var currentRange: Range<Int>?
      var currentBounds: CGRect?
      var removed = false
      func flush() {
        if let range = currentRange, let rectangle = currentBounds,
          let text = String(data: bytes.subdata(in: range), encoding: .utf8) {
          retained.append(.init(text: text, bounds: .init(x: rectangle.minX, y: rectangle.minY,
            width: rectangle.width, height: rectangle.height), recognitionConfidence: observation.recognitionConfidence))
        }
        currentRange = nil; currentBounds = nil
      }
      for word in observation.words {
        guard let localized = raster.sourceBounds(rectangle(word.bounds)),
          let text = String(data: bytes.subdata(in: word.utf8Range), encoding: .utf8) else {
          throw WikiError.unavailable("OCR 단어의 원문 위치를 확인할 수 없습니다.")
        }
        if nearby.contains(where: { overlaps(localized, $0.bounds) && comparable($0.text) == comparable(text) }) {
          removed = true; flush()
        } else {
          currentRange = (currentRange?.lowerBound ?? word.utf8Range.lowerBound)..<word.utf8Range.upperBound
          currentBounds = currentBounds.map { $0.union(rectangle(localized)) } ?? rectangle(localized)
        }
      }
      guard removed else { return [whole] }
      guard completeWords else {
        throw WikiError.unavailable("OCR 단어의 위치가 불완전하여 중복을 안전하게 구분할 수 없습니다.")
      }
      flush()
      return retained
    }
  }

  private static func rectangle(_ bounds: WikiPDFBounds) -> CGRect {
    CGRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height)
  }

  /// Shared rendering and the inverse transform used by legacy OCR and native document structure.
  /// The producer and rendering calculation order used by stored scan citations are unchanged.
  struct Raster {
    let image: CGImage
    let area: CGRect
    let crop: CGRect
    let raster: CGRect
    let rasterToPDF: CGAffineTransform


    func sourceBounds(_ rectangle: CGRect) -> WikiPDFBounds? {
      let pixels = CGRect(x: rectangle.minX * raster.width, y: rectangle.minY * raster.height,
        width: rectangle.width * raster.width, height: rectangle.height * raster.height)
      let region = pixels.applying(rasterToPDF).intersection(area)
      guard WikiPDFOCR.isFiniteRectangle(region) else { return nil }
      let bounds = WikiPDFBounds(x: (region.minX - crop.minX) / crop.width,
        y: (region.minY - crop.minY) / crop.height, width: region.width / crop.width, height: region.height / crop.height)
      return bounds.isNormalized ? bounds : nil
    }
  }

  static func rasterize(_ page: PDFPage, in imageRegion: CGRect? = nil) throws -> Raster? {
    try Task.checkCancellation()
    guard let pdfPage = page.pageRef, pdfPage.rotationAngle.isMultiple(of: 90) else { return nil }
    let crop = page.bounds(for: .cropBox)
    guard isFiniteRectangle(crop) else { return nil }
    let area = imageRegion.map { $0.intersection(crop) } ?? crop
    guard isFiniteRectangle(area) else { return nil }

    let quarterTurn = !pdfPage.rotationAngle.isMultiple(of: 180)
    let width = quarterTurn ? area.height : area.width
    let height = quarterTurn ? area.width : area.height
    let scale = min(maximumScale, maximumEdge / max(width, height))
    let rasterWidth = Int((width * scale).rounded(.up))
    let rasterHeight = Int((height * scale).rounded(.up))
    guard rasterWidth >= 32, rasterHeight >= 32,
      let context = CGContext(data: nil, width: min(rasterWidth, Int(maximumEdge)),
        height: min(rasterHeight, Int(maximumEdge)), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }

    let raster = CGRect(x: 0, y: 0, width: context.width, height: context.height)
    let pdfToRaster: CGAffineTransform
    if imageRegion != nil {
      let uprightBox = CGRect(x: 0, y: 0, width: quarterTurn ? crop.height : crop.width,
        height: quarterTurn ? crop.width : crop.height)
      let upright = pdfPage.getDrawingTransform(.cropBox, rect: uprightBox, rotate: 0, preserveAspectRatio: true)
      let tile = area.applying(upright)
      guard isFiniteRectangle(tile) else { return nil }
      let fitted = min(raster.width / tile.width, raster.height / tile.height)
      pdfToRaster = upright.concatenating(.init(translationX: -tile.minX, y: -tile.minY))
        .concatenating(.init(scaleX: fitted, y: fitted))
    } else {
      // Preserve the full-page producer used by saved scan citations.
      pdfToRaster = pdfPage.getDrawingTransform(.cropBox, rect: raster, rotate: 0, preserveAspectRatio: true)
    }
    let determinant = pdfToRaster.a * pdfToRaster.d - pdfToRaster.b * pdfToRaster.c
    guard determinant.isFinite, determinant != 0 else { return nil }
    let rasterToPDF = pdfToRaster.inverted()
    guard [rasterToPDF.a, rasterToPDF.b, rasterToPDF.c, rasterToPDF.d, rasterToPDF.tx, rasterToPDF.ty]
      .allSatisfy(\.isFinite) else { return nil }

    context.setFillColor(gray: 1, alpha: 1)
    context.fill(raster)
    context.concatenate(pdfToRaster)
    context.clip(to: area)
    context.drawPDFPage(pdfPage)
    try Task.checkCancellation()
    guard let image = context.makeImage() else { return nil }
    return Raster(image: image, area: area, crop: crop, raster: raster, rasterToPDF: rasterToPDF)
  }

  private static func uniqueText(_ candidate: VNRecognizedText, bounds: WikiPDFBounds,
    existingText: [WikiPDFTextRegion], sourceBounds: (CGRect) -> WikiPDFBounds?) throws -> [WikiPDFTextRegion] {
    let text = candidate.string
    let whole = WikiPDFTextRegion(text: text, bounds: bounds, recognitionConfidence: Double(candidate.confidence))
    let nearby = existingText.filter { overlaps(bounds, $0.bounds) }
    if nearby.isEmpty { return [whole] }
    let comparisonText = comparable(text)
    if nearby.contains(where: { comparable($0.text) == comparisonText }) { return [] }

    // A caption or an invisible text overlay can account for only part of an
    // OCR line. Suppress matching words at the same location and keep the rest.
    var retained: [Range<String.Index>] = []
    var current: Range<String.Index>?
    var removedWord = false
    for word in text.split(whereSeparator: \.isWhitespace) {
      try Task.checkCancellation()
      let range = word.startIndex..<word.endIndex
      let wordBounds = (try? candidate.boundingBox(for: range)).flatMap { sourceBounds($0.boundingBox) }
      let duplicate = wordBounds.map { box in
        nearby.contains { overlaps(box, $0.bounds) && comparable($0.text) == comparable(String(word)) }
      } ?? false
      if duplicate {
        if let current { retained.append(current) }
        current = nil
        removedWord = true
      } else { current = (current?.lowerBound ?? range.lowerBound)..<range.upperBound }
    }
    guard removedWord else { return [whole] }
    if let current { retained.append(current) }
    return retained.compactMap { range in
      guard let box = try? candidate.boundingBox(for: range), let localized = sourceBounds(box.boundingBox) else { return nil }
      return WikiPDFTextRegion(text: String(text[range]), bounds: localized, recognitionConfidence: Double(candidate.confidence))
    }
  }

  private static func comparable(_ text: String) -> String {
    text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private static func overlaps(_ first: WikiPDFBounds, _ second: WikiPDFBounds) -> Bool {
    let width = min(first.x + first.width, second.x + second.width) - max(first.x, second.x)
    let height = min(first.y + first.height, second.y + second.height) - max(first.y, second.y)
    return width > 0 && height > 0 && width * height >= min(first.width * first.height, second.width * second.height) * 0.55
  }

  private static func isFiniteRectangle(_ rectangle: CGRect) -> Bool {
    [rectangle.minX, rectangle.minY, rectangle.maxX, rectangle.maxY].allSatisfy(\.isFinite)
      && rectangle.width > 0 && rectangle.height > 0
  }
}

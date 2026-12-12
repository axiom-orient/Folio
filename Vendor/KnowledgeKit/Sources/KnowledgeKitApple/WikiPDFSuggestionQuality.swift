import Foundation

/// Screens model input only. An OCR score is a signal for withholding text,
/// while the normal extractor remains the reader for every saved citation.
enum WikiPDFSuggestionQuality {
  private static let minimumRecognitionConfidence = 0.85
  private static let minimumScanCharacters = 12

  static func screen(_ blocks: [WikiKnowledgeEvidence], on page: WikiPDFKnowledgePage)
    -> (blocks: [WikiKnowledgeEvidence], issue: WikiKnowledgePDFInputIssue?) {
    let lowConfidence: [WikiPDFEvidenceRegion: [Range<Int>]] = Dictionary(uniqueKeysWithValues: page.regions.compactMap { region in
      guard region.identity.kind == .ocrUnreviewed else { return nil }
      let belowThreshold = region.page.regions.compactMap { line -> Range<Int>? in
        guard let score = line.recognitionConfidence, !(minimumRecognitionConfidence...1).contains(score) else { return nil }
        return line.byteRange
      }
      return (region.identity, belowThreshold)
    })
    var admitted = blocks.filter { block in
      guard !block.text.unicodeScalars.contains("\u{FFFD}") else { return false }
      guard let representation = block.pdfRegion, representation.kind == .ocrUnreviewed,
        case .pdf(_, _, let range, _, _) = block.location else { return true }
      let byteRange = range.lowerBound..<range.upperBound
      return readableCharacters(block.text) > 0
        && lowConfidence[representation, default: []].allSatisfy { !$0.overlaps(byteRange) }
    }
    if page.native.extraction != .textLayer && admitted.reduce(0, { $0 + readableCharacters($1.text) }) < minimumScanCharacters {
      admitted.removeAll()
    }
    let excluded = blocks.count - admitted.count
    let reason: WikiKnowledgePDFInputIssue.Reason
    if excluded > 0 { reason = .insufficientQuality }
    else if admitted.isEmpty { reason = page.recognitionFailed ? .recognitionFailed : .noText }
    else { return (admitted, nil) }
    return (admitted, .init(pageIndex: page.native.pageIndex, reason: reason,
      excludedBlocks: excluded, hasUsableInput: !admitted.isEmpty))
  }

  private static func readableCharacters(_ text: String) -> Int {
    text.unicodeScalars.reduce(into: 0) { count, scalar in
      if CharacterSet.alphanumerics.contains(scalar) { count += 1 }
    }
  }
}

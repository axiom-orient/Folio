import CoreGraphics
import Foundation
import FolioKnowledge

/// A host-selected local recognizer. Calls are synchronous so source rechecks
/// remain in the workspace's existing I/O lane. Never used as a failure fallback.
public protocol WikiPDFOCRProvider: Sendable {
  /// Stable engine, model bytes and recognition settings identity. Changing any
  /// of these requires a new ID; existing quotations retain their old producer.
  var identifier: String { get }
  func recognize(_ image: CGImage) throws -> [WikiPDFOCRObservation]
}

public struct WikiPDFOCRWord: Sendable {
  /// Half-open UTF-8 offsets in the enclosing observation's unchanged text.
  public let utf8Range: Range<Int>
  /// Normalized image coordinates, with a bottom-left origin.
  public let bounds: WikiPDFBounds

  public init(utf8Range: Range<Int>, bounds: WikiPDFBounds) {
    self.utf8Range = utf8Range; self.bounds = bounds
  }
}

public struct WikiPDFOCRObservation: Sendable {
  public let text: String
  /// Normalized image coordinates, with a bottom-left origin.
  public let bounds: WikiPDFBounds
  /// Actual word locations allow native text overlays to be removed without
  /// discarding the remaining OCR text or inventing proportional coordinates.
  public let words: [WikiPDFOCRWord]
  /// Optional engine score in 0...1. It is an input filter signal, not a calibrated probability.
  public let recognitionConfidence: Double?

  public init(text: String, bounds: WikiPDFBounds, words: [WikiPDFOCRWord] = []) {
    self.init(text: text, bounds: bounds, words: words, recognitionConfidence: nil)
  }

  public init(text: String, bounds: WikiPDFBounds, words: [WikiPDFOCRWord] = [], recognitionConfidence: Double?) {
    self.text = text; self.bounds = bounds; self.words = words
    self.recognitionConfidence = recognitionConfidence
  }
}

/// Captures the trusted host's selection once. Stored evidence chooses its own
/// exact reader profile; a new search selection never rewrites legacy producers.
struct WikiPDFOCRProfile: Sendable {
  let provider: (any WikiPDFOCRProvider)?
  private let providerID: String?
  static let apple = WikiPDFOCRProfile(provider: nil)

  init(provider: (any WikiPDFOCRProvider)?) {
    self.provider = provider; providerID = provider?.identifier
  }

  var identifier: String {
    providerID.map { "folio.ocr.\($0).crop2200.fit.unique.v1" }
      ?? (WikiPDFOCR.identifier + "." + WikiPDFOCR.regionalIdentifier)
  }

  func validate() throws {
    guard let providerID else { return }
    guard provider?.identifier == providerID else {
      throw WikiError.unavailable("OCR 공급자의 버전이 변경됐습니다.")
    }
    guard !providerID.isEmpty, providerID.utf8.count <= 240, !providerID.hasPrefix("apple-"),
      providerID.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
        || (97...122).contains($0) || [45, 46, 95].contains($0) }) else {
      throw WikiError.invalidSource("OCR 공급자의 고정 식별자가 올바르지 않습니다.")
    }
  }

  func producer(imageIndex: Int?) -> String {
    if providerID != nil { return identifier + (imageIndex == nil ? ".page" : ".image") + ".layout.v1" }
    return (imageIndex == nil ? WikiPDFOCR.identifier : WikiPDFOCR.regionalIdentifier) + ".layout.v1"
  }

  func accepts(_ region: WikiPDFEvidenceRegion) -> Bool {
    region.kind == .ocrUnreviewed && region.producer == producer(imageIndex: region.imageIndex)
  }
}

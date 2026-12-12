import CoreGraphics
import Foundation
import Synchronization
import FolioKnowledge
import FolioKnowledgeApple
import FolioPaddleBridge

/// Optional, local Korean/English OCR. No model is loaded at construction.
/// A call owns its CPU sessions; no downloads, worker process or failure fallback.
public struct FolioPaddleOCR: WikiPDFOCRProvider {
  private static let gate = Mutex(())
  private static let files = [
    "det.mnn": "945745e4ee741fca2cce057c1f900132516425120b6d62e2d76a8e7fda0d8018",
    "rec.mnn": "c55ecd24f787a9fdcb33c3987ba220d291370c4691503a822f742d625422a830",
    "ppocrv5_korean_dict.txt": "a88071c68c01707489baa79ebe0405b7beb5cca229f4fc94cc3ef992328802d7"
  ]
  private static let policy = "paddleocr-v5-korean.mnn3.6.2.cpu-fp32-t1.opencv5.1.det-type0-max960.db-0.3-0.6-unclip1.5.rec48-max3200-batch1.ctc-runs-inverse.v1"
  public let identifier: String
  private let modelDirectory: URL?

  public init() { self.init(modelDirectory: nil) }

  // Only the tests can replace resources. Production always reads the package's
  // pinned model files, never an environment variable or arbitrary host download.
  init(modelDirectory: URL?) {
    self.modelDirectory = modelDirectory
    identifier = "paddleocr-v5-ko-en.cpu." + SourceDigest.sha256(Self.policy
      + Self.files.sorted { $0.key < $1.key }.map { $0.key + ":" + $0.value }.joined(separator: ";"))
  }

  public func recognize(_ image: CGImage) throws -> [WikiPDFOCRObservation] {
    try Task.checkCancellation()
    return try Self.gate.withLock { _ in
      try Task.checkCancellation()
      return try autoreleasepool { try recognizeLocked(image) }
    }
  }

  private func recognizeLocked(_ image: CGImage) throws -> [WikiPDFOCRObservation] {
    guard image.width > 0, image.height > 0, image.width <= 2_200, image.height <= 2_200,
      let version = FOPaddleRuntimeVersion(), String(cString: version) == "3.6.2" else {
      throw WikiError.unavailable("이 이미지에 사용할 오프라인 OCR 구성이 올바르지 않습니다.")
    }
    guard let directory = modelDirectory ?? Bundle.module.resourceURL else {
      throw WikiError.unavailable("한국어·영어 OCR 모델을 찾을 수 없습니다.")
    }
    for (file, hash) in Self.files {
      let bytes = try Data(contentsOf: directory.appendingPathComponent(file), options: .mappedIfSafe)
      guard SourceDigest.sha256(bytes) == hash else {
        throw WikiError.unavailable("OCR 모델이 등록된 버전과 다릅니다.")
      }
    }
    let grayscale: CGImage
    if image.bitsPerComponent == 8, image.bitsPerPixel == 8,
      image.colorSpace?.model == .monochrome, image.alphaInfo == .none { grayscale = image }
    else {
      guard let context = CGContext(data: nil, width: image.width, height: image.height,
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { throw WikiError.unavailable("OCR 이미지를 준비할 수 없습니다.") }
      let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
      context.setFillColor(gray: 1, alpha: 1); context.fill(area); context.draw(image, in: area)
      guard let copy = context.makeImage() else { throw WikiError.unavailable("OCR 이미지를 준비할 수 없습니다.") }
      grayscale = copy
    }
    guard let data = grayscale.dataProvider?.data, let pixels = CFDataGetBytePtr(data),
      CFDataGetLength(data) >= grayscale.bytesPerRow * grayscale.height else {
      throw WikiError.unavailable("OCR 이미지 바이트를 읽을 수 없습니다.")
    }
    let result = withExtendedLifetime(data) {
      FOPaddleRecognize(pixels, CFDataGetLength(data), Int32(grayscale.width), Int32(grayscale.height), Int32(grayscale.bytesPerRow),
        directory.appendingPathComponent("det.mnn").path,
        directory.appendingPathComponent("rec.mnn").path,
        directory.appendingPathComponent("ppocrv5_korean_dict.txt").path,
        { _ in Task.isCancelled ? 1 : 0 }, nil)
    }
    guard let result else { throw WikiError.unavailable("오프라인 OCR 실행을 준비할 수 없습니다.") }
    defer { FOPaddleResultDelete(result) }
    try Task.checkCancellation()
    if let cause = FOPaddleResultError(result) {
      throw NSError(domain: "com.axient.Folio.OfflineOCR", code: 1, userInfo: [
        NSLocalizedDescriptionKey: "PDF의 글자를 인식하지 못했습니다.",
        NSUnderlyingErrorKey: NSError(domain: "Folio.Paddle.Native", code: 1,
          userInfo: [NSLocalizedDescriptionKey: String(cString: cause)])
      ])
    }
    let count = FOPaddleResultCount(result)
    guard count >= 0, count <= 1_000 else { throw WikiError.unavailable("OCR 영역의 개수를 확인할 수 없습니다.") }
    var observations: [WikiPDFOCRObservation] = []
    observations.reserveCapacity(count)
    for index in 0..<count {
      try Task.checkCancellation()
      guard let value = FOPaddleResultText(result, index), let text = String(validatingCString: value),
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw WikiError.unavailable("OCR 문자열이 올바르지 않습니다.")
      }
      let bounds = try normalized(FOPaddleResultBounds(result, index), image: grayscale)
      let wordCount = FOPaddleResultWordCount(result, index)
      guard wordCount >= 0, wordCount <= text.utf8.count else { throw WikiError.unavailable("OCR 단어 범위를 확인할 수 없습니다.") }
      var words: [WikiPDFOCRWord] = []
      words.reserveCapacity(wordCount)
      for offset in 0..<wordCount {
        let word = FOPaddleResultWord(result, index, offset)
        guard word.utf8Begin >= 0, word.utf8End > word.utf8Begin, word.utf8End <= text.utf8.count else {
          throw WikiError.unavailable("OCR 단어 범위가 올바르지 않습니다.")
        }
        words.append(.init(utf8Range: word.utf8Begin..<word.utf8End,
          bounds: try normalized(word.bounds, image: grayscale)))
      }
      let confidence = FOPaddleResultConfidence(result, index)
      guard (0...1).contains(confidence) else { throw WikiError.unavailable("OCR 판독 점수를 확인할 수 없습니다.") }
      observations.append(.init(text: text, bounds: bounds, words: words, recognitionConfidence: confidence))
    }
    return observations
  }

  private func normalized(_ rectangle: FOPaddleBounds, image: CGImage) throws -> WikiPDFBounds {
    let bounds = WikiPDFBounds(x: rectangle.x / Double(image.width),
      y: 1 - (rectangle.y + rectangle.height) / Double(image.height),
      width: rectangle.width / Double(image.width), height: rectangle.height / Double(image.height))
    guard bounds.isNormalized else { throw WikiError.unavailable("OCR 원문 위치를 확인할 수 없습니다.") }
    return bounds
  }
}

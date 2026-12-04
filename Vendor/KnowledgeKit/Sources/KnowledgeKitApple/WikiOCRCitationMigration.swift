import Foundation
import PDFKit
import FolioKnowledge

/// The stored Apple transcript is historical, not a successful OCR reinspection.
public struct WikiOCRCitationOrigin: Sendable, Identifiable {
  let binding: WikiOCRCitationBinding
  public let preview: WikiKnowledgePDFPreview
  public var id: String { binding.key }
  public var evidence: WikiKnowledgeEvidence { binding.evidence }
}

struct WikiOCRCitationBinding: Codable, Hashable, Sendable {
  let notePath: String
  let noteRevision: String
  let noteID: String
  let evidence: WikiKnowledgeEvidence
  var key: String { SourceDigest.sha256(notePath + "\0" + noteRevision + "\0" + evidence.id) }
}

/// Immutable, read-only comparison. Only candidates in this exact review can be approved.
public struct WikiOCRCitationMigrationReview: Sendable {
  public let origin: WikiOCRCitationOrigin
  public let candidates: [WikiKnowledgeEvidence]
  public var recordID: String { "ocr-migration-" + origin.id }

  /// A comparison snapshot, not publication or a new current-source certificate.
  public func comparisonPreview(replacementIDs: [String]) throws -> WikiKnowledgePDFPreview {
    guard !replacementIDs.isEmpty, Set(replacementIDs).count == replacementIDs.count,
      replacementIDs.allSatisfy({ id in candidates.contains { $0.id == id } }) else { throw WikiError.changedSource }
    return try migrationPDFPreview(data: origin.preview.data, evidence: candidates.filter { replacementIDs.contains($0.id) })
  }
}

public struct WikiOCRCitationMigration: Codable, Hashable, Sendable {
  public let id: String
  let binding: WikiOCRCitationBinding
  public let replacements: [WikiKnowledgeEvidence]
  public let operationID: UUID
  public var original: WikiKnowledgeEvidence { binding.evidence }
  public var originalNotePath: String { binding.notePath }
  public var originalNoteRevision: String { binding.noteRevision }
  private enum CodingKeys: String, CodingKey { case id = "recordID", binding, replacements, operationID }

  func validate() throws {
    guard id == "ocr-migration-" + binding.key, (1...8).contains(replacements.count),
      Set(replacements.map(\.id)).count == replacements.count,
      let region = original.pdfRegion, WikiPDFOCRProfile.apple.accepts(region),
      replacements.allSatisfy({ Self.sameTarget($0, original: original) }) else { throw WikiError.changedSource }
  }

  static func sameTarget(_ candidate: WikiKnowledgeEvidence, original: WikiKnowledgeEvidence) -> Bool {
    guard candidate.source == original.source, let oldRegion = original.pdfRegion,
      let region = candidate.pdfRegion, region.kind == .ocrUnreviewed,
      !WikiPDFOCRProfile.apple.accepts(region), region.imageIndex == oldRegion.imageIndex,
      case .pdf(let oldPage, _, _, _, let oldBounds) = original.location,
      case .pdf(let page, _, _, _, let bounds) = candidate.location,
      oldPage == page, !bounds.isEmpty, bounds.allSatisfy(\.isNormalized) else { return false }
    // Eligibility for human comparison, never an epsilon in quotation verification.
    return bounds.contains { next in oldBounds.contains { old in
      min(next.x + next.width, old.x + old.width) > max(next.x, old.x)
        && min(next.y + next.height, old.y + old.height) > max(next.y, old.y)
    } }
  }
}

public struct WikiOCRCitationMigrationRecord: Sendable {
  public let migration: WikiOCRCitationMigration
  public let relativePath: String
  public let revision: String
}

public struct WikiOCRCitationMigrationOperationStatus: Sendable {
  public let recordID: String
  public let relativePath: String
  public let resultRevision: String
  public let operation: WikiOperationStatus
  public let sourceObserved: Bool
  public let currentness: WikiKnowledgeRecordCurrentness
}

public enum WikiOCRCitationMigrationState: Sendable {
  case ready
  case saved(WikiOCRCitationMigrationRecord, WikiOCRCitationMigrationOperationStatus)
  /// Observe only. This may also be a known historical commit whose note is missing.
  case pending(WikiOCRCitationMigrationOperationStatus)
}

extension WikiWorkspace {
  /// Opens only the original bytes and *stored* position, explicitly for migration.
  /// This does not replace previewKnowledgePDF or certify the old transcript.
  public func savedAppleOCRCitation(notePath: String, noteRevision: String, attachmentPath: String,
    pageIndex: Int, evidenceID: String) throws -> WikiOCRCitationOrigin? {
    let values = try savedKnowledgeEvidence(notePath: notePath, noteRevision: noteRevision) ?? []
    guard let evidence = values.first(where: { $0.id == evidenceID }),
      let region = evidence.pdfRegion, WikiPDFOCRProfile.apple.accepts(region) else { return nil }
    guard evidence.source.relativePath == attachmentPath,
      case .pdf(let page, _, _, _, _) = evidence.location, page == pageIndex else { throw WikiError.changedSource }
    let noteBytes = try knowledgeRead(path: notePath, maximumBytes: 256 * 1024)
    let note = try WikiMarkdownParser.document(relativePath: notePath, bytes: noteBytes)
    let binding = WikiOCRCitationBinding(notePath: notePath, noteRevision: noteRevision, noteID: note.id, evidence: evidence)
    let preview = try validateOCRCitationBinding(binding)
    return .init(binding: binding, preview: preview)
  }

  public func reviewOCRCitationMigration(_ origin: WikiOCRCitationOrigin) throws -> WikiOCRCitationMigrationReview {
    try pdfOCRProfile.validate()
    guard pdfOCRProfile.provider != nil else { throw WikiError.unavailable("새 인용에 사용할 OCR을 연결해 주세요.") }
    guard case .ready = try ocrCitationMigrationState(origin) else {
      throw WikiError.conflict("이전 이관 기록과 저장 결과를 먼저 확인해 주세요.")
    }
    let preview = try validateOCRCitationBinding(origin.binding)
    guard preview.data == origin.preview.data else { throw WikiError.changedSource }
    let old = origin.evidence
    guard case .pdf(let pageIndex, _, _, _, _) = old.location else { throw WikiError.changedSource }
    var candidates: [WikiKnowledgeEvidence] = []
    let images = old.pdfRegion?.imageIndex.map { [pageIndex: Set([$0])] }
    try WikiPDFExtractor.forEachKnowledgePage(preview.data, pageIndices: [pageIndex],
      mixedImageIndices: images, ocr: pdfOCRProfile) { page in
      for region in page.regions where pdfOCRProfile.accepts(region.identity) {
        let found = try knowledgePDFBlocks(region.page, source: old.source,
          sourceRevision: old.source.indexRevision, region: region.identity)
        candidates += found.filter { WikiOCRCitationMigration.sameTarget($0, original: old) }
      }
      if page.recognitionFailed { throw WikiError.unavailable("새 OCR 인용을 읽지 못했습니다. 기존 인용은 보존했습니다.") }
    }
    guard !candidates.isEmpty else { throw WikiError.unavailable("기존 위치와 겹치는 새 인용이 없습니다. 원문에서 근거를 다시 찾아 주세요.") }
    guard candidates.count <= 64 else { throw WikiError.unavailable("대조할 인용이 너무 많습니다. 원문에서 범위를 좁혀 주세요.") }
    _ = try validateOCRCitationBinding(origin.binding)
    try pdfOCRProfile.validate()
    return .init(origin: origin, candidates: candidates)
  }

  /// Calling this is the explicit approval of the chosen text and actual positions.
  /// It creates a new derived record; the source note and old descriptor stay untouched.
  public func prepareOCRCitationMigration(_ review: WikiOCRCitationMigrationReview,
    replacementIDs: [String], operationID: UUID) async throws -> WikiPreparedEdit {
    guard (1...8).contains(replacementIDs.count), Set(replacementIDs).count == replacementIDs.count,
      replacementIDs.allSatisfy({ id in review.candidates.contains { $0.id == id } }) else {
      throw WikiError.invalidSource("대조한 새 인용을 1–8개 선택해 주세요.")
    }
    guard case .ready = try ocrCitationMigrationState(review.origin) else {
      throw WikiError.conflict("이전 이관 기록과 저장 결과를 먼저 확인해 주세요.")
    }
    let chosen = review.candidates.filter { replacementIDs.contains($0.id) }
    let migration = WikiOCRCitationMigration(id: review.recordID,
      binding: review.origin.binding, replacements: chosen, operationID: operationID)
    try migration.validate()
    guard chosen.allSatisfy({ $0.pdfRegion.map(pdfOCRProfile.accepts) == true }) else { throw WikiError.changedSource }
    return try await prepareKnowledgeRecord(.ocrMigration(migration), relativePath: nil,
      expectedRevision: nil, operationID: operationID)
  }

  public func executeOCRCitationMigration(_ plan: WikiPreparedEdit) async throws -> WikiWriteReceipt {
    try await executeKnowledgeRecord(plan, role: "ocrMigration", idempotencyKey: nil)
  }

  public func previewOCRCitationMigration(_ record: WikiOCRCitationMigrationRecord) throws -> WikiKnowledgePDFPreview {
    let bytes = try knowledgeRead(path: record.relativePath, maximumBytes: 256 * 1024)
    guard SourceDigest.sha256(bytes) == record.revision else { throw WikiError.changedSource }
    let document = try WikiMarkdownParser.document(relativePath: record.relativePath, bytes: bytes)
    guard let raw = try knowledgeRecord(document, role: "ocrMigration"),
      case .ocrMigration(let value) = raw.payload, value == record.migration else { throw WikiError.changedSource }
    _ = try readKnowledgeEvidence(value.replacements)
    guard let first = value.replacements.first else { throw WikiError.changedSource }
    let (_, pdf) = try knowledgeCurrentSource(first.source)
    return try migrationPDFPreview(data: pdf, evidence: value.replacements)
  }

  public func ocrCitationMigrationOperationStatus(operationID: UUID) throws -> WikiOCRCitationMigrationOperationStatus {
    let value = try knowledgeRecordOperationStatus(operationID, role: "ocrMigration")
    return .init(recordID: value.id, relativePath: value.relativePath, resultRevision: value.resultRevision,
      operation: value.operation, sourceObserved: value.sourceObserved, currentness: value.currentness)
  }

  /// Discovery after relaunch reads existing records/operations, never executes them.
  public func ocrCitationMigrationState(_ origin: WikiOCRCitationOrigin) throws -> WikiOCRCitationMigrationState {
    try requireKnowledgeAccess()
    let id = "ocr-migration-" + origin.id
    let path = "notes/" + id + ".md"
    let bytes: Data?
    do { bytes = try knowledgeRead(path: path, maximumBytes: 256 * 1024) }
    catch where Self.migrationMissingFile(error) { bytes = nil }
    if let bytes {
      let document = try WikiMarkdownParser.document(relativePath: path, bytes: bytes)
      guard let raw = try knowledgeRecord(document, role: "ocrMigration"),
        case .ocrMigration(let value) = raw.payload, value.binding == origin.binding,
        value.id == id else { throw WikiError.changedSource }
      let status = try ocrCitationMigrationOperationStatus(operationID: value.operationID)
      guard raw.revision == status.resultRevision, status.sourceObserved else { throw WikiError.changedSource }
      return .saved(.init(migration: value, relativePath: path, revision: raw.revision), status)
    }
    let operations = try ocrMigrationOperations(binding: origin.binding)
    let pending = operations.filter { $0.operation.state != .notObserved || $0.sourceObserved }
    guard pending.count <= 1 else { throw WikiError.conflict("여러 이관 작업의 결과를 확인해야 합니다.") }
    if let value = pending.first { return .pending(value) }
    return .ready
  }

  /// Synchronous in the existing writer before intent. No old OCR request here.
  @discardableResult func validateOCRCitationBinding(_ binding: WikiOCRCitationBinding) throws -> WikiKnowledgePDFPreview {
    try requireKnowledgeAccess()
    guard try WikiPath.validate(binding.notePath).hasPrefix("notes/"),
      let stored = try savedKnowledgeEvidence(notePath: binding.notePath, noteRevision: binding.noteRevision),
      stored.contains(binding.evidence) else { throw WikiError.changedSource }
    let noteBytes = try knowledgeRead(path: binding.notePath, maximumBytes: 256 * 1024)
    guard SourceDigest.sha256(noteBytes) == binding.noteRevision,
      try WikiMarkdownParser.document(relativePath: binding.notePath, bytes: noteBytes).id == binding.noteID else { throw WikiError.changedSource }
    let old = binding.evidence
    guard old.source.kind == .pdf, let region = old.pdfRegion, WikiPDFOCRProfile.apple.accepts(region),
      region.groupIndex >= 0, region.imageIndex.map({ $0 >= 0 }) ?? true,
      !old.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      case .pdf(let pageIndex, let label, let range, let pageHash, let bounds) = old.location,
      pageIndex >= 0, range.lowerBound >= 0, range.upperBound >= range.lowerBound,
      range.upperBound - range.lowerBound == old.text.utf8.count,
      range.startLine > 0, range.endLine >= range.startLine,
      pageHash.utf8.count == 64, pageHash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
      !bounds.isEmpty, bounds.allSatisfy(\.isNormalized),
      try knowledgeEvidence(source: old.source, sourceIndexRevision: old.source.indexRevision,
        text: old.text, location: old.location, pdfRegion: region).id == old.id else { throw WikiError.changedSource }
    let (_, bytes) = try knowledgeCurrentSource(old.source)
    guard let document = PDFDocument(data: bytes), pageIndex < document.pageCount,
      let page = document.page(at: pageIndex),
      (page.label ?? String(pageIndex + 1)).utf8.elementsEqual(label.utf8) else { throw WikiError.changedSource }
    // This is a historical-position preview, not a layout/OCR reinspection.
    // Resolve the image through the normal extractor only for the new review;
    // an unsupported unrelated image must not prevent opening stored bounds.
    return .init(data: bytes, pageIndex: pageIndex, label: label, bounds: bounds, usesOCR: true)
  }

  static func migrationMissingFile(_ error: Error) -> Bool {
    (error as? CocoaError)?.code == .fileNoSuchFile || (error as? CocoaError)?.code == .fileReadNoSuchFile
      || (error as? POSIXError)?.code == .ENOENT
  }
}

private func migrationPDFPreview(data: Data, evidence: [WikiKnowledgeEvidence]) throws -> WikiKnowledgePDFPreview {
  guard let first = evidence.first, case .pdf(let page, let label, _, _, _) = first.location else { throw WikiError.changedSource }
  var all: [WikiPDFBounds] = []
  for item in evidence {
    guard case .pdf(let index, _, _, _, let bounds) = item.location, index == page else { throw WikiError.changedSource }
    all += bounds
  }
  return .init(data: data, pageIndex: page, label: label, bounds: all, usesOCR: true)
}

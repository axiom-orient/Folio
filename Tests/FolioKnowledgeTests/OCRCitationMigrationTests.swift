import Foundation
import Testing
import FolioKnowledge
@testable import FolioKnowledgeApple
import FolioOCR

@Suite(.serialized) struct OCRCitationMigrationTests {
  @Test func historicalPositionListsAreNotTruncatedByMigration() async throws {
    let f = try await MigrationFixture(storedBoundsCount: 65); defer { f.remove() }
    let origin = try await f.origin()
    #expect(origin.preview.bounds.count == 65)
    #expect(origin.evidence == f.old)
    #expect(try f.noteBytes().count < 65_536)
    await f.workspace.close()
  }

  @Test func explicitApprovalPreservesTheOldQuoteAndReopensTheNewLocation() async throws {
    let f = try await MigrationFixture(); defer { f.remove() }
    let origin = try await f.origin()
    #expect(origin.evidence.text.contains("41"))
    #expect(origin.preview.data == f.pdf)
    let before = try f.noteBytes()
    let review = try await f.workspace.reviewOCRCitationMigration(origin)
    let chosen = try #require(review.candidates.first { $0.text.contains("Copper") && $0.text.contains("42") })
    #expect(try f.noteBytes() == before)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("notes/ocr-migration-" + origin.id + ".md").path))
    let plan = try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    #expect(try f.noteBytes() == before)
    let receipt = try await f.workspace.executeOCRCitationMigration(plan)
    let state = try await f.workspace.ocrCitationMigrationState(origin)
    guard case .saved(let record, let status) = state else { Issue.record("Expected a saved migration"); return }
    #expect(status.operation.state == .committed && status.sourceObserved && status.currentness == .current)
    #expect(record.revision == receipt.sourceRevision)
    #expect(record.migration.original == origin.evidence && record.migration.replacements == [chosen])
    #expect(record.migration.originalNoteRevision == SourceDigest.sha256(before))
    let savedPreview = try await f.workspace.previewSavedKnowledgePDF(notePath: record.relativePath,
      noteRevision: record.revision, attachmentPath: chosen.source.relativePath, pageIndex: 0, evidenceID: chosen.id)
    let preview = try #require(savedPreview)
    guard case .pdf(_, _, _, _, let bounds) = chosen.location else { Issue.record("Expected PDF"); return }
    #expect(preview.bounds == bounds && preview.data == f.pdf)
    #expect(try await f.workspace.readKnowledgeEvidence(chosen) == chosen.text)
    #expect(try f.noteBytes() == before && Data(contentsOf: f.pdfURL) == f.pdf)
    #expect(try await f.workspace.knowledgeInventory().sources.allSatisfy { $0.documentID != record.migration.id })
    #expect(try await f.workspace.knowledgeConceptInventory().diagnostics.isEmpty)
    #expect(try await f.workspace.knowledgeAssertionInventory().diagnostics.isEmpty)
    // Export only these synthetic originals for the separate simulator UI setup.
    if let path = ProcessInfo.processInfo.environment["FOLIO_MIGRATION_EVIDENCE_DIR"] {
      let directory = URL(fileURLWithPath: path)
      try f.pdf.write(to: directory.appendingPathComponent("LegacyOCRTables.pdf"))
      struct Descriptor: Encodable { let text: String; let location: WikiKnowledgeLocation; let pdfRegion: WikiPDFEvidenceRegion? }
      try JSONEncoder().encode(Descriptor(text: origin.evidence.text, location: origin.evidence.location,
        pdfRegion: origin.evidence.pdfRegion)).write(to: directory.appendingPathComponent("LegacyMigrationDescriptor.json"))
    }
    await f.workspace.close()
  }

  @Test(arguments: ["pdf", "owner", "note"])
  func changedOriginalOrSavedNoteCannotUseAnEarlierReview(target: String) async throws {
    let f = try await MigrationFixture(); defer { f.remove() }
    let origin = try await f.origin()
    let review = try await f.workspace.reviewOCRCitationMigration(origin)
    let chosen = try #require(review.candidates.first)
    let path = target == "pdf" ? f.pdfURL : f.root.appendingPathComponent(target == "owner" ? "notes/book.md" : "notes/legacy.md")
    var changed = try Data(contentsOf: path); changed.append(contentsOf: "\n% changed after review\n".utf8)
    try changed.write(to: path)
    await #expect(throws: WikiError.changedSource) {
      try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    }
    #expect(try Data(contentsOf: path) == changed)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("notes/ocr-migration-" + origin.id + ".md").path))
    await f.workspace.close()
  }

  @Test func selectionAndApprovedPayloadCannotBeSubstituted() async throws {
    let f = try await MigrationFixture(); defer { f.remove() }
    let review = try await f.workspace.reviewOCRCitationMigration(f.origin())
    await #expect(throws: WikiError.self) {
      try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: ["not-in-review"], operationID: UUID())
    }
    let chosen = try #require(review.candidates.first)
    let plan = try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    let changed = Data((plan.after + "\nUnapproved addition\n").utf8)
    let forged = WikiPreparedEdit(operationID: plan.operationID, workspaceID: plan.workspaceID,
      workspaceRevision: plan.workspaceRevision, relativePath: plan.relativePath, expectedRevision: nil,
      resultRevision: SourceDigest.sha256(changed), replacementBytes: changed, before: plan.before,
      after: String(decoding: changed, as: UTF8.self))
    await #expect(throws: WikiError.changedSource) { try await f.workspace.executeOCRCitationMigration(forged) }
    #expect(try await f.workspace.ocrCitationMigrationOperationStatus(operationID: plan.operationID).operation.state == .notObserved)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent(plan.relativePath).path))
    // A note edit after preparation must also fail at the writer boundary.
    var note = try f.noteBytes(); note.append(contentsOf: "\n<!-- later edit -->\n".utf8)
    try note.write(to: f.root.appendingPathComponent("notes/legacy.md"))
    await #expect(throws: WikiError.changedSource) { try await f.workspace.executeOCRCitationMigration(plan) }
    #expect(try f.noteBytes() == note)
    await f.workspace.close()
  }

  @Test(arguments: [false, true])
  func receiptAndUncertainPublicationRemainObservableAfterReopening(removeReceipt: Bool) async throws {
    let f = try await MigrationFixture(); defer { f.remove() }
    let origin = try await f.origin()
    let review = try await f.workspace.reviewOCRCitationMigration(origin)
    let chosen = try #require(review.candidates.first)
    let plan = try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    _ = try await f.workspace.executeOCRCitationMigration(plan)
    let bytes = try Data(contentsOf: f.root.appendingPathComponent(plan.relativePath))
    if removeReceipt {
      let directory = await f.workspace.receiptDirectory
      try FileManager.default.removeItem(at: directory.appendingPathComponent(plan.operationID.uuidString + ".json"))
    }
    await f.workspace.close()
    let reopened = try WikiWorkspace(root: f.root, localStateDirectory: f.base.appendingPathComponent("State"), pdfOCRProvider: FolioPaddleOCR())
    guard case .saved(let record, let status) = try await reopened.ocrCitationMigrationState(origin) else {
      Issue.record("The existing publication must be discovered without replay"); return
    }
    #expect(record.revision == plan.resultRevision && status.sourceObserved)
    #expect(status.operation.state == (removeReceipt ? .uncertain : .committed))
    await #expect(throws: WikiError.self) {
      try await reopened.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    }
    #expect(try Data(contentsOf: f.root.appendingPathComponent(plan.relativePath)) == bytes)
    if !removeReceipt {
      var changed = f.pdf; changed.append(contentsOf: "\n% source changed\n".utf8); try changed.write(to: f.pdfURL)
      let historical = try await reopened.ocrCitationMigrationOperationStatus(operationID: plan.operationID)
      #expect(historical.operation.state == .committed && historical.currentness == .changed)
      let receipt = try await reopened.executeOCRCitationMigration(plan)
      #expect(receipt.sourceRevision == plan.resultRevision)
    }
    await reopened.close()
  }

  @Test func uncertainIntentWithoutPublicationBlocksNewApprovalAndNeverReplays() async throws {
    let f = try await MigrationFixture(); defer { f.remove() }
    let origin = try await f.origin()
    let review = try await f.workspace.reviewOCRCitationMigration(origin)
    let chosen = try #require(review.candidates.first)
    let plan = try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    struct Intent: Encodable {
      let operationID: UUID; let workspaceID: UUID; let workspaceRevision: String
      let relativePath: String; let resultRevision: String
    }
    let directory = await f.workspace.receiptDirectory
    try JSONEncoder().encode(Intent(operationID: plan.operationID, workspaceID: plan.workspaceID,
      workspaceRevision: plan.workspaceRevision, relativePath: plan.relativePath, resultRevision: plan.resultRevision))
      .write(to: directory.appendingPathComponent(plan.operationID.uuidString + ".intent.json"))
    guard case .pending(let status) = try await f.workspace.ocrCitationMigrationState(origin) else {
      Issue.record("Expected uncertain status"); return
    }
    #expect(status.operation.state == .uncertain && !status.sourceObserved)
    await #expect(throws: WikiError.self) {
      try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    }
    await #expect(throws: WikiError.self) { try await f.workspace.executeOCRCitationMigration(plan) }
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent(plan.relativePath).path))
    #expect(try Data(contentsOf: f.pdfURL) == f.pdf)
    await f.workspace.close()
  }

  @Test(arguments: [false, true])
  func malformedOrMissingRecoveryCannotBeMistakenForNoPriorOperation(removeBinding: Bool) async throws {
    let f = try await MigrationFixture(); defer { f.remove() }
    let origin = try await f.origin()
    let review = try await f.workspace.reviewOCRCitationMigration(origin)
    let chosen = try #require(review.candidates.first)
    let plan = try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    let ledger = f.base.appendingPathComponent("State/KnowledgeOperations/" + plan.operationID.uuidString.lowercased() + ".json")
    let journal = f.base.appendingPathComponent("State/OperationReceipts/" + plan.operationID.uuidString + ".intent.json")
    try JSONSerialization.data(withJSONObject: ["operationID": plan.operationID.uuidString, "relativePath": plan.relativePath]).write(to: journal)
    if removeBinding { try FileManager.default.removeItem(at: ledger) }
    else {
      var fields = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: ledger)) as? [String: Any])
      fields["ocrMigration"] = NSNull()
      try JSONSerialization.data(withJSONObject: fields).write(to: ledger)
    }
    await #expect(throws: WikiError.self) { try await f.workspace.ocrCitationMigrationState(origin) }
    await #expect(throws: WikiError.self) {
      try await f.workspace.prepareOCRCitationMigration(review, replacementIDs: [chosen.id], operationID: UUID())
    }
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent(plan.relativePath).path))
    await f.workspace.close()
  }
}

private struct MigrationFixture {
  let fixture: KnowledgeFixture
  var base: URL { fixture.base }
  var root: URL { fixture.root }
  var workspace: WikiWorkspace { fixture.workspace }
  let pdf: Data
  var pdfURL: URL { root.appendingPathComponent("attachments/book.pdf") }
  let old: WikiKnowledgeEvidence

  init(storedBoundsCount: Int? = nil) async throws {
    fixture = try KnowledgeFixture(pdfOCRProvider: FolioPaddleOCR())
    pdf = try structureTablePDF()
    let root = fixture.root, workspace = fixture.workspace
    try pdf.write(to: root.appendingPathComponent("attachments/book.pdf"))
    try fixture.write("---\nid: book\n---\n# Book\n[Original](../attachments/book.pdf)\n", path: "notes/book.md")
    let inventory = try await workspace.knowledgeInventory()
    let source = try #require(inventory.sources.first { $0.kind == .pdf })
    struct Descriptor: Decodable { let text: String; let location: WikiKnowledgeLocation; let pdfRegion: WikiPDFEvidenceRegion }
    let url = try #require(Bundle.module.url(forResource: "LegacyAutoOCRQuotation", withExtension: "json", subdirectory: "Fixtures"))
    let descriptor = try JSONDecoder().decode(Descriptor.self, from: Data(contentsOf: url))
    let location: WikiKnowledgeLocation
    if let count = storedBoundsCount, case .pdf(let page, let label, let range, let hash, let bounds) = descriptor.location {
      location = .pdf(pageIndex: page, label: label, range: range, pageSHA256: hash,
        bounds: (0..<count).map { bounds[$0 % bounds.count] })
    } else { location = descriptor.location }
    let text = descriptor.text.replacingOccurrences(of: "42", with: "41")
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    var identity = Data(source.indexRevision.utf8)
    identity.append(try encoder.encode(location)); identity.append(try encoder.encode(descriptor.pdfRegion)); identity.append(contentsOf: text.utf8)
    old = .init(id: SourceDigest.sha256(identity), text: text, source: source, location: location, pdfRegion: descriptor.pdfRegion)
    struct Provenance: Encodable {
      let version = 1
      let evidence: [Entry]
      struct Entry: Encodable { let evidence: WikiKnowledgeEvidence }
    }
    let metadata = try WikiMarkdownEditor.jsonMetadataScalar(encoder.encode(Provenance(evidence: [.init(evidence: old)])))
    try fixture.write("---\nid: legacy\nfolio_knowledge_note: true\nfolio_knowledge_provenance: " + metadata
      + "\n---\n# 이전에 저장한 인용\n\n" + (try old.savedCitationMarkdown(from: "notes/legacy.md")) + "\n", path: "notes/legacy.md")
  }
  func noteBytes() throws -> Data { try Data(contentsOf: root.appendingPathComponent("notes/legacy.md")) }
  func origin() async throws -> WikiOCRCitationOrigin {
    let origin = try await workspace.savedAppleOCRCitation(notePath: "notes/legacy.md", noteRevision: SourceDigest.sha256(noteBytes()),
      attachmentPath: "attachments/book.pdf", pageIndex: 0, evidenceID: old.id)
    return try #require(origin)
  }
  func remove() { fixture.remove() }
}

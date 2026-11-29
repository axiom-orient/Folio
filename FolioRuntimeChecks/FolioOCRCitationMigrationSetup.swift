#if os(iOS) && targetEnvironment(simulator)
import Foundation
import XCTest
import FolioKnowledge
import FolioKnowledgeApple
import FolioOCR
import Markdown

/// Creates only a fresh synthetic local library in the designated Simulator.
/// No product test hook, physical device, cloud or existing source replacement.
@MainActor final class FolioOCRCitationMigrationSetup: XCTestCase {
  func testCreateIsolatedLegacyCitationLibrary() async throws {
    let bundle = Bundle(for: Self.self)
    let pdf = try Data(contentsOf: XCTUnwrap(bundle.url(forResource: "LegacyOCRTables", withExtension: "pdf")))
    struct Descriptor: Decodable { let text: String; let location: WikiKnowledgeLocation; let pdfRegion: WikiPDFEvidenceRegion }
    let descriptor = try JSONDecoder().decode(Descriptor.self,
      from: Data(contentsOf: XCTUnwrap(bundle.url(forResource: "LegacyAutoOCRQuotation", withExtension: "json"))))
    let id = UUID()
    let root = try WikiWorkspaceAccess.localRoot(workspaceID: id, create: true)
    try WikiWorkspace.create(at: root, name: "OCR 인용 이관 검증", workspaceID: id)
    try pdf.write(to: root.appendingPathComponent("attachments/book.pdf"))
    let owner = Data("---\nid: migration-book\n---\n# 표 원문\n[PDF](../attachments/book.pdf)\n".utf8)
    try owner.write(to: root.appendingPathComponent("notes/book.md"))
    let defaults = UserDefaults.standard
    let namespace = defaults.string(forKey: "Folio.localKnowledgeNamespace").flatMap(UUID.init(uuidString:)) ?? UUID()
    defaults.set(namespace.uuidString, forKey: "Folio.localKnowledgeNamespace")
    let access = WikiWorkspaceAccess(pdfOCRProvider: FolioPaddleOCR())
    let workspace = try await access.open(.localManaged(workspaceID: id),
      localStateRoot: FileManager.default.temporaryDirectory.appendingPathComponent("MigrationSetup-" + UUID().uuidString),
      managedLocalKnowledgeNamespace: namespace)
    let inventory = try await workspace.knowledgeInventory()
    let source = try XCTUnwrap(inventory.sources.first { $0.kind == .pdf })
    let text = descriptor.text.replacingOccurrences(of: "42", with: "41")
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    var identity = Data(source.indexRevision.utf8)
    identity.append(try encoder.encode(descriptor.location)); identity.append(try encoder.encode(descriptor.pdfRegion)); identity.append(contentsOf: text.utf8)
    let evidence = WikiKnowledgeEvidence(id: SourceDigest.sha256(identity), text: text, source: source,
      location: descriptor.location, pdfRegion: descriptor.pdfRegion)
    struct Provenance: Encodable {
      let version = 1; let evidence: [Entry]
      struct Entry: Encodable { let evidence: WikiKnowledgeEvidence }
    }
    let json = try encoder.encode(Provenance(evidence: [.init(evidence: evidence)]))
    let scalar = String(decoding: try encoder.encode(String(decoding: json, as: UTF8.self)), as: UTF8.self)
    let note = Data(("---\nid: migration-legacy\nfolio_knowledge_note: true\nfolio_knowledge_provenance: " + scalar
      + "\n---\n# 이전에 저장한 인용\n\n## [표 원문 · 1쪽](../attachments/book.pdf#page=1&folio-quote=" + evidence.id
      + ")\n\n> Copper\n> 41\n> W/(m K)\n").utf8)
    try note.write(to: root.appendingPathComponent("notes/legacy.md"))
    // A normal imported-note representation exercises inline PDF reading too.
    let readingID = UUID().uuidString.lowercased()
    let readingPath = "attachments/" + readingID + "-읽기 자료.pdf"
    try pdf.write(to: root.appendingPathComponent(readingPath))
    let filename = "읽기 자료.pdf"
    let link = "../" + (try XCTUnwrap(readingPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)))
    let body = Paragraph(Link(destination: link, Markdown.Text(WikiMarkdownEditor.literalInline(filename)))).format()
    let readingNote = "---\nid: \(readingID)\n---\n\n" + WikiMarkdownEditor.literalHeading(filename) + "\n\n" + body + "\n"
    try Data(readingNote.utf8).write(to: root.appendingPathComponent("notes/reading.md"))
    defaults.set(try encoder.encode(WikiWorkspaceLocation.localManaged(workspaceID: id)), forKey: "Folio.location")
    let record: [String: Any] = ["scope": "synthetic local iOS Simulator library", "root": root.path,
      "workspaceID": id.uuidString, "pdfSHA256": SourceDigest.sha256(pdf), "ownerSHA256": SourceDigest.sha256(owner),
      "legacyNoteSHA256": SourceDigest.sha256(note), "oldEvidenceID": evidence.id]
    let bytes = try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
    print("FOLIO_MIGRATION_UI_FIXTURE " + String(decoding: bytes, as: UTF8.self))
    let attachment = XCTAttachment(data: bytes, uniformTypeIdentifier: "public.json")
    attachment.name = "MigrationUIFixture.json"; attachment.lifetime = .keepAlways; add(attachment)
    await access.close()
  }
}
#endif

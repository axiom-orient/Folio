import Foundation
import Testing
import FolioKnowledge
import FolioKnowledgeApple
@testable import FolioCore

@MainActor @Suite struct FolioProductCommandsTests {
  @Test func documentsAndFileJournalUseTheSamePreparedCommandPath() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let host = try fixture.host()
    try await host.open()
    #expect(!FileManager.default.fileExists(atPath: fixture.root.path))
    #expect(try await host.call("folio_workspace_create", argumentsJSON: json(["name": ""])).isError)
    #expect(!FileManager.default.fileExists(atPath: fixture.root.path))
    _ = try await call(host, "folio_workspace_create", ["name": "My library"])
    for path in ["../escape.md", "_ontology.md"] {
      let invalid = try await host.call("folio_source_prepare", argumentsJSON: json(["action": "create", "path": path, "text": "# Invalid target"]))
      #expect(invalid.isError && invalid.exitCode == 2)
      let body = try #require(JSONSerialization.jsonObject(with: Data(invalid.json.utf8)) as? [String: Any])
      #expect(body["planID"] == nil)
    }
    let oversized = try await host.call("folio_source_prepare", argumentsJSON: json(["action": "create", "text": String(repeating: "x", count: 256 * 1024)]))
    #expect(oversized.isError && oversized.exitCode == 2)
    #expect((try await call(host, "folio_operation", [:])["pendingPlans"] as? [String])?.isEmpty == true)
    let malformedCursor = try await host.call("folio_documents", argumentsJSON: json(["cursor": Data("[]".utf8).base64EncodedString()]))
    #expect(malformedCursor.isError && malformedCursor.exitCode == 2)
    let prepared = try await call(host, "folio_source_prepare", ["action": "create",
      "text": "---\ncustom: keep\ntags: [one]\n---\n# Original\n\nA useful thought.\n"])
    let plan = try string(prepared, "planID"), documentID = try string(prepared, "documentID")
    #expect((prepared["preview"] as? [String: Any])?["after"] as? String != nil)
    _ = try await call(host, "folio_execute", ["planID": plan])
    let document = try await call(host, "folio_document_read", ["documentID": documentID])
    let edited = try await call(host, "folio_source_prepare", ["action": "metadata", "documentID": documentID,
      "expectedRevision": try string(document, "revision"), "title": "Renamed"])
    _ = try await call(host, "folio_execute", ["planID": try string(edited, "planID")])
    let after = try await call(host, "folio_document_read", ["documentID": documentID])
    #expect(try string(after, "text").contains("custom: keep"))
    #expect(try string(after, "text").contains("one"))

    let folder = try await call(host, "folio_file_prepare", ["action": "createFolder", "path": "notes/Archive"])
    _ = try await call(host, "folio_execute", ["planID": try string(folder, "planID")])
    let entries = try await call(host, "folio_library", [:])
    let sourcePath = try string(after, "path")
    let rows = try #require(entries["items"] as? [[String: Any]])
    let entry = try #require(rows.first { $0["path"] as? String == sourcePath })
    let move = try await call(host, "folio_file_prepare", ["action": "move", "path": sourcePath,
      "to": "notes/Archive/moved.md", "expectedRevision": try string(entry, "revision")])
    let moveID = try string(move, "planID")
    _ = try await call(host, "folio_execute", ["planID": moveID])
    let replay = try await call(host, "folio_execute", ["planID": moveID])
    #expect(replay["status"] as? String == "committed")
    #expect(try await string(call(host, "folio_document_read", ["documentID": documentID]), "path") == "notes/Archive/moved.md")

    let next = try await call(host, "folio_library", [:])
    let archive = try #require((next["items"] as? [[String: Any]])?.first { $0["path"] as? String == "notes/Archive" })
    let trash = try await call(host, "folio_file_prepare", ["action": "trash", "path": "notes/Archive", "expectedRevision": try string(archive, "revision")])
    _ = try await call(host, "folio_execute", ["planID": try string(trash, "planID")])
    let trashed = try await call(host, "folio_library", ["area": "trash"])
    let trashEntry = try #require((trashed["items"] as? [[String: Any]])?.first)
    let restore = try await call(host, "folio_file_prepare", ["action": "restore",
      "trashID": try string(trashEntry, "trashID"), "expectedRevision": try string(trashEntry, "revision")])
    _ = try await call(host, "folio_execute", ["planID": try string(restore, "planID")])
    #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("notes/Archive/moved.md").path))
    let forged = try await host.call("folio_source_prepare", argumentsJSON: json(["action": "create",
      "text": "---\nfolio_knowledge_note: true\n---\n# Forged\n"]))
    #expect(forged.isError)
    try await host.close()
  }

  @Test func fileGrantsImportsAndArtifactsSurviveTheNextCLIProcess() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let host = try fixture.host(); try await host.open()
    _ = try await call(host, "folio_workspace_create", ["name": "Portable"])
    let input = fixture.base.appendingPathComponent("selected.md")
    let original = Data("# Imported\n\nOnly the selected bytes.\n".utf8)
    try original.write(to: input)
    let grant = try host.admitInputFile(input)
    let prepared = try await call(host, "folio_import_prepare", ["fileID": grant])
    try FileManager.default.removeItem(at: input)
    try await host.close()
    let reopened = try fixture.host(); try await reopened.open()
    let receipt = try await call(reopened, "folio_execute", ["planID": try string(prepared, "planID")])
    #expect(receipt["status"] as? String == "committed")
    let imported = try await call(reopened, "folio_document_read", ["documentID": try string(prepared, "documentID")])
    #expect(try string(imported, "text").contains("Only the selected bytes."))

    let binary = fixture.base.appendingPathComponent("asset.bin"); try Data([1, 2, 3, 4]).write(to: binary)
    let binaryID = try reopened.admitInputFile(binary)
    let attachment = try await call(reopened, "folio_import_prepare", ["fileID": binaryID])
    let attachmentID = try string(attachment, "planID")
    let committed = try await call(reopened, "folio_execute", ["planID": attachmentID])
    #expect(committed["status"] as? String == "committed" && committed["attachmentStatus"] as? String == "copied")
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appendingPathComponent("attachments").path).count == 1)
    _ = try await call(reopened, "folio_execute", ["planID": attachmentID])
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appendingPathComponent("attachments").path).count == 1)
    let exported = try await call(reopened, "folio_export", ["kind": "sourceZIP"])
    let artifact = try #require(exported["artifact"] as? [String: Any])
    let artifactID = try string(artifact, "id")
    let archive = try reopened.artifactURL(id: artifactID)
    let oldWorkspace = try string(try await call(reopened, "folio_workspace", [:]), "workspaceID")
    try await reopened.close()
    let restoredHost = try fixture.host(root: fixture.base.appendingPathComponent("restored"))
    try await restoredHost.open()
    let archiveID = try restoredHost.admitInputFile(archive)
    let restored = try await call(restoredHost, "folio_workspace_import", ["fileID": archiveID])
    #expect(restored["workspaceID"] as? String == oldWorkspace)
    #expect(try await call(restoredHost, "folio_workspace_import", ["fileID": archiveID])["status"] as? String == "observed")
    try await restoredHost.close()
  }

  @Test func uploadIsBoundedResumableAndCannotForgeDerivedRecords() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let host = try fixture.host(); try await host.open()
    _ = try await call(host, "folio_workspace_create", ["name": "Inputs"])
    let bytes = Data("# Uploaded\n\nA complete file.\n".utf8)
    let id = try host.beginInput(name: "remote.md", size: bytes.count, sha256: SourceDigest.sha256(bytes))
    let half = bytes.count / 2
    #expect(try host.appendInput(id: id, offset: 0, data: bytes.prefix(half)) == half)
    #expect(try host.appendInput(id: id, offset: 0, data: bytes.prefix(half)) == half)
    #expect(throws: WikiError.self) { try host.appendInput(id: id, offset: 0, data: Data(repeating: 0, count: half)) }
    #expect(throws: WikiError.self) { try host.finishInput(id: id) }
    try await host.close()
    let reopened = try fixture.host(); try await reopened.open()
    #expect(try reopened.appendInput(id: id, offset: half, data: bytes.suffix(from: half)) == bytes.count)
    #expect(try reopened.finishInput(id: id) == id)
    #expect(try reopened.finishInput(id: id) == id)
    let prepared = try await call(reopened, "folio_import_prepare", ["fileID": id])
    _ = try await call(reopened, "folio_execute", ["planID": try string(prepared, "planID")])
    let forged = Data("---\nfolio_knowledge_note: true\n---\n# Claimed user record\n".utf8)
    let forgedID = try reopened.beginInput(name: "forged.md", size: forged.count, sha256: SourceDigest.sha256(forged))
    _ = try reopened.appendInput(id: forgedID, offset: 0, data: forged)
    _ = try reopened.finishInput(id: forgedID)
    let result = try await reopened.call("folio_import_prepare", argumentsJSON: json(["fileID": forgedID]))
    #expect(result.isError)
    try await reopened.close()
    let readOnly = try fixture.host(access: .readOnly); try await readOnly.open()
    #expect(try await readOnly.call("folio_input", argumentsJSON: json(["action": "begin", "name": "x",
      "size": 0, "sha256": SourceDigest.sha256(Data())])).isError)
    try await readOnly.close()
  }

  @Test func sourcedPreparationKeepsTheOriginalStrictV1QuotationContract() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    try WikiWorkspace.create(at: fixture.root, name: "Evidence")
    let original = Data("---\nid: source\n---\n# Evidence\nRecall improves retrieval practice.\n".utf8)
    try original.write(to: fixture.root.appendingPathComponent("notes/source.md"))
    let session = FolioSession(configuration: fixture.configuration)
    try await session.openWorkspace(at: fixture.root)
    let tools = try session.knowledgeTools(access: .readWrite)
    try tools.ensureCommandResources()
    let evidence = try #require(try await session.knowledgeAnswer("Recall").evidence.first)
    let handle = try tools.commandResources.rememberEvidence(evidence)
    let payload: [String: Any] = ["action": "sourcedAssertion", "evidence": [["handle": handle]],
      "assertion": ["statement": ["text": evidence.text, "origin": "quoted",
        "citations": [["evidenceID": handle, "quote": evidence.text]]],
        "polarity": "unspecified", "conceptIDs": [], "conditions": []]]
    let prepared = try await call(tools, "folio_source_prepare", payload)
    _ = try await call(tools, "folio_execute", ["planID": try string(prepared, "planID")])
    let saved = try await session.readKnowledgeAssertion(id: string(prepared, "documentID"))
    #expect(saved.assertion.schemaVersion == 1 && saved.assertion.statement.origin == .quoted)
    let selected = try await call(tools, "folio_find", ["kind": "assertion", "documentID": "source"])
    #expect((selected["nodes"] as? [Any])?.count == 1 && selected["selectedDocumentID"] as? String == "source")
    let exported = try await call(tools, "folio_export", ["kind": "knowledgeJSONLD", "documentID": "source"])
    #expect(exported["selectedDocumentID"] as? String == "source" && exported["diagnostics"] as? [String] != nil)
    let record = ["kind": "assertion", "recordID": saved.assertion.id]
    let outside = try await tools.call("folio_read", argumentsJSON: json(["node": record, "documentID": "missing-source"]))
    #expect(outside.isError && !outside.json.contains(evidence.text))
    #expect(try Data(contentsOf: fixture.root.appendingPathComponent("notes/source.md")) == original)
    try await session.close()
  }

  private func json(_ value: [String: Any]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
  }
  private func call(_ service: any FolioCommandService, _ name: String, _ input: [String: Any]) async throws -> [String: Any] {
    let result = try await service.call(name, argumentsJSON: json(input))
    guard !result.isError, let body = try JSONSerialization.jsonObject(with: Data(result.json.utf8)) as? [String: Any] else {
      throw WikiError.invalidSource(result.json)
    }
    return body
  }
  private func string(_ object: [String: Any], _ key: String) throws -> String {
    try #require(object[key] as? String)
  }
  @MainActor private struct Fixture {
    let base: URL
    let root: URL
    let configuration: FolioConfiguration
    init() throws {
      base = FileManager.default.temporaryDirectory.appendingPathComponent("FolioProducts-" + UUID().uuidString)
      root = base.appendingPathComponent("source")
      try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
      configuration = try FolioConfiguration(stateDirectory: base.appendingPathComponent("state"), namespace: "folio.product.tests")
    }
    func host(root: URL? = nil, access: FolioKnowledgeToolAccess = .readWrite) throws -> FolioCommandHost {
      try .init(configuration: configuration, sourceRoot: root ?? self.root, access: access, producerID: "folio.tests", origin: .automation)
    }
    func cleanup() { try? FileManager.default.removeItem(at: base) }
  }
}

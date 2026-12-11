import Foundation
import Testing
import FolioCore
import FolioMCPBridge
import FolioMCPConnection
import MCP
import MCPStdioClient

@Suite @MainActor struct FolioMCPIntegrationTests {
  @Test(.timeLimit(.minutes(1))) func mountedWorkspaceSupportsDiscoveryChangesAndRestartedObservation() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolioMCP-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: base) }
    let source = base.appendingPathComponent("Source"), state = base.appendingPathComponent("State")
    try FolioSession.createWorkspace(at: source, name: "Agent fixture")

    try await withClient(source: source, state: state, writable: false) { client in
      #expect(try await client.discover().supportedVersions == ["2026-07-28"])
      let listed = try await client.listTools()
      #expect(Set(listed.tools.map(\.name)) == Set(FolioCommandHost.catalogue(access: .readOnly).map(\.name)))
      #expect(listed.tools.allSatisfy { $0.outputSchema != nil })
      #expect(try await call(client, "folio_find")["nodes"]?.arrayValue?.isEmpty == true)
      await #expect(throws: MCPClientError.self) {
        try await client.callTool(MCPCallToolParams(name: "folio_prepare", arguments: [
          "action": .string("concept"), "name": .string("권한 없는 기록")]))
      }
    }

    let saved = try await withClient(source: source, state: state, writable: true) { client in
      #expect(Set(try await client.listTools().tools.map(\.name)) == Set(FolioCommandHost.catalogue(access: .readWrite).map(\.name)))
      // The actual SDK validates the published output schema. Source preview
      // must have the same object shape as other preparations over MCP.
      let sourcePlan = try await call(client, "folio_source_prepare", ["action": .string("create"),
        "text": .string("# 큰 원문\n\n" + String(repeating: "readable source ", count: 14_000))])
      #expect(sourcePlan["preview"]?.objectValue?["after"]?.stringValue?.contains("큰 원문") == true)
      let sourcePlanID = try #require(sourcePlan["planID"]?.stringValue)
      _ = try await call(client, "folio_execute", ["planID": .string(sourcePlanID)])
      let sourceID = try #require(sourcePlan["documentID"]?.stringValue)
      let document = try await call(client, "folio_document_read", ["documentID": .string(sourceID)])
      let scoped = try await call(client, "folio_find", ["kind": .string("assertion"), "documentID": .string(sourceID)])
      #expect(scoped["nodes"]?.arrayValue?.isEmpty == true && scoped["selectedDocumentID"] == .string(sourceID))
      let metadata = try await call(client, "folio_source_prepare", ["action": .string("metadata"),
        "documentID": .string(sourceID), "expectedRevision": try #require(document["revision"]), "title": .string("수정한 제목")])
      #expect(metadata["preview"]?.objectValue?["after"]?.stringValue?.contains("수정한 제목") == true)
      _ = try await call(client, "folio_discard", ["planID": try #require(metadata["planID"])])
      for (name, kind) in [("학습 활동", "class"), ("학습 실험", "class"), ("내 실험 A", "individual")] {
        _ = try await save(client, ["action": .string("concept"), "name": .string(name), "nodeKind": .string(kind)])
      }
      let activity = try await find(client, "학습 활동")
      let experimentClass = try await find(client, "학습 실험")
      let experiment = try await find(client, "내 실험 A")
      _ = try await save(client, ["action": .string("relation"), "subject": experimentClass,
        "object": activity, "predicateID": .string("urn:folio:predicate:subclassOf")])
      let planID = try await save(client, ["action": .string("relation"), "subject": experiment,
        "object": experimentClass, "predicateID": .string("urn:folio:predicate:instanceOf")])
      let query = try await call(client, "folio_query", ["node": experiment])
      #expect(query["relations"]?.arrayValue?.contains {
        $0.objectValue?["object"] == activity && $0.objectValue?["direct"] == .bool(false)
          && $0.objectValue?["proof"]?.arrayValue?.count == 2
      } == true)
      return SavedFlow(node: experiment, parent: activity, planID: planID)
    }

    try await withClient(source: source, state: state, writable: false) { client in
      let node = try await call(client, "folio_read", ["node": saved.node])
      #expect(node["node"]?.objectValue?["reference"] == saved.node)
      #expect(node["node"]?.objectValue?["origin"] == .string("modelProposal"))
      let operation = try await call(client, "folio_operation", ["planID": .string(saved.planID)])
      #expect(operation["planID"] == .string(saved.planID))
      #expect(operation["status"] == .string("committed"))
      let path = try await call(client, "folio_query", ["node": saved.node, "to": saved.parent])
      #expect(path["paths"]?.arrayValue?.isEmpty == false)
    }
    try await proxyReadsTheSameNode(source: source, base: base, expected: saved.node)
  }

  @Test(.timeLimit(.minutes(1))) func macCLIUsesTheSameCatalogueAndPersistsAutomationAcrossProcesses() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolioCLI-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: base) }
    let source = base.appendingPathComponent("Source"), state = base.appendingPathComponent("State")
    let schema = try await cli(["--schema", "--state-directory", state.path], input: .object([:]), base: base)
    #expect(schema.code == 0)
    #expect(Set(schema.json.arrayValue?.compactMap { $0.objectValue?["name"]?.stringValue } ?? [])
      == Set(FolioCommandHost.catalogue(access: .readWrite).map(\.name)))
    #expect(!FileManager.default.fileExists(atPath: state.path))
    let mount = ["--workspace", source.path, "--state-directory", state.path]
    let created = try await cli(["folio_workspace_create", "--allow-writes"] + mount,
      input: .object(["name": .string("CLI fixture")]), base: base)
    #expect(created.code == 0 && created.json.objectValue?["ok"] == .bool(true))
    let input: MCPJSONValue = .object(["action": .string("concept"), "name": .string("CLI 내 개념")])
    let denied = try await cli(["folio_prepare"] + mount, input: input, base: base)
    #expect(denied.code == 4 && denied.json.objectValue?["ok"] == .bool(false))
    let prepared = try await cli(["folio_prepare", "--allow-writes"] + mount, input: input, base: base)
    #expect(prepared.code == 0 && prepared.json.objectValue?["status"] == .string("prepared"))
    let planID = try #require(prepared.json.objectValue?["planID"]?.stringValue)
    let node = try #require(prepared.json.objectValue?["node"])
    let executed = try await cli(["folio_execute", "--allow-writes"] + mount,
      input: .object(["planID": .string(planID)]), base: base)
    #expect(executed.code == 0 && executed.json.objectValue?["status"] == .string("committed"))
    let read = try await cli(["folio_read"] + mount, input: .object(["node": node]), base: base)
    #expect(read.json.objectValue?["node"]?.objectValue?["origin"] == .string("automation"))
    #expect(read.json.objectValue?["scope"]?.objectValue?["host"] == .string("com.folio.cli"))
    let external = base.appendingPathComponent("selected.md")
    try Data("---\nid: cli-import\n---\n# CLI 원문\n\n보존할 본문\n".utf8).write(to: external)
    let imported = try await cli(["folio_import_prepare", "--allow-writes", "--file", external.path] + mount,
      input: .object([:]), base: base, useInputFile: true)
    #expect(imported.code == 0)
    let importPlan = try #require(imported.json.objectValue?["planID"]?.stringValue)
    try Data("선택 후 바뀐 외부 파일\n".utf8).write(to: external)
    let importExecution = try await cli(["folio_execute", "--allow-writes"] + mount,
      input: .object(["planID": .string(importPlan)]), base: base)
    #expect(importExecution.code == 0)
    let notes = try FileManager.default.contentsOfDirectory(at: source.appendingPathComponent("notes"), includingPropertiesForKeys: nil)
    #expect(try notes.contains { try String(contentsOf: $0, encoding: .utf8).contains("보존할 본문") })
    let archive = base.appendingPathComponent("export.zip")
    let exported = try await cli(["folio_export", "--output", archive.path] + mount,
      input: .object(["kind": .string("sourceZIP")]), base: base)
    #expect(exported.code == 0 && exported.json.objectValue?["artifact"]?.objectValue?["id"]?.stringValue != nil)
    let archiveBytes = try Data(contentsOf: archive)
    #expect(!archiveBytes.isEmpty)
    let blocked = try await cli(["folio_export", "--output", archive.path] + mount,
      input: .object(["kind": .string("sourceZIP")]), base: base)
    #expect(blocked.code == 2)
    #expect(try Data(contentsOf: archive) == archiveBytes)
    try await withClient(source: source, state: state, writable: false) { client in
      let found = try await call(client, "folio_find", ["query": .string("CLI 내 개념")])
      #expect(found["nodes"]?.arrayValue?.first?.objectValue?["reference"] == node)
      #expect(found["scope"]?.objectValue?["host"] == .string("com.folio.mcp"))
    }
  }

  private struct SavedFlow: Sendable {
    let node: MCPJSONValue
    let parent: MCPJSONValue
    let planID: String
  }

  private func withClient<Output: Sendable>(source: URL, state: URL, writable: Bool,
    perform: @MainActor (MCPClient) async throws -> Output
  ) async throws -> Output {
    var arguments = ["--workspace", source.path, "--state-directory", state.path]
    if writable { arguments.append("--allow-writes") }
    return try await withStdioClient(arguments: arguments, perform: perform)
  }

  private func withStdioClient<Output: Sendable>(arguments: [String],
    perform: @MainActor (MCPClient) async throws -> Output
  ) async throws -> Output {
    let transport = MCPStdioClientTransport(configuration: try MCPStdioClientConfiguration(
      executableURL: binary("FolioMCP"), arguments: arguments))
    let client = try MCPClient(transport: transport, configuration: MCPClientConfiguration(
      implementation: MCPImplementation(name: "FolioMCPFixture", version: "1.0.0"),
      capabilities: MCPClientCapabilities(), requestTimeout: .seconds(15)))
    do {
      let result = try await perform(client)
      await transport.shutdown()
      return result
    } catch {
      await transport.shutdown()
      throw error
    }
  }

  private func proxyReadsTheSameNode(source: URL, base: URL, expected: MCPJSONValue) async throws {
    let host = try FolioCommandHost(configuration: FolioConfiguration(stateDirectory: base.appendingPathComponent("PeerState"),
      namespace: "com.folio.peer"), sourceRoot: source, access: .readOnly, producerID: "folio.peer", origin: .automation)
    try await host.open()
    let profile = try FolioMCPPairingProfile.generate()
    let connection = try FolioMCPConnectionServer(server: FolioMCPBridge.server(for: host), profile: profile,
      configuration: FolioMCPConnectionConfiguration(advertisesBonjour: false))
    do {
      let endpoint = try await connection.start()
      let shared = try profile.withDirectEndpoint(host: "127.0.0.1", port: endpoint.port)
      let file = base.appendingPathComponent("private-pairing.json")
      try JSONEncoder().encode(shared).write(to: file, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      try await withStdioClient(arguments: ["--connect", file.path]) { client in
        #expect(try await client.discover().supportedVersions == ["2026-07-28"])
        let found = try await call(client, "folio_find", ["query": .string("내 실험 A")])
        #expect(found["nodes"]?.arrayValue?.first?.objectValue?["reference"] == expected)
        #expect(found["scope"]?.objectValue?["host"] == .string("com.folio.peer"))
      }
      await connection.stop()
      try await host.close()
    } catch {
      await connection.stop()
      try? await host.close()
      throw error
    }
  }

  private func binary(_ name: String) throws -> URL {
    let integration = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    var candidates = [URL]()
    if let path = ProcessInfo.processInfo.environment["FOLIO_TEST_BINARY_DIR"] {
      candidates.append(URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(name))
    }
    candidates += [".build/debug/" + name, ".build/out/Products/Debug/" + name]
      .map { integration.appendingPathComponent($0) }
    return try #require(candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) })
  }

  private func cli(_ arguments: [String], input: MCPJSONValue, base: URL, useInputFile: Bool = false) async throws -> (code: Int32, json: MCPJSONValue) {
    let id = UUID().uuidString
    let inputURL = base.appendingPathComponent(id + ".input"), outputURL = base.appendingPathComponent(id + ".output")
    let errorURL = base.appendingPathComponent(id + ".error")
    try input.encoded().write(to: inputURL)
    try Data().write(to: outputURL); try Data().write(to: errorURL)
    let source = try FileHandle(forReadingFrom: inputURL), output = try FileHandle(forWritingTo: outputURL)
    let errors = try FileHandle(forWritingTo: errorURL)
    defer { try? source.close(); try? output.close(); try? errors.close() }
    let process = Process()
    process.executableURL = try binary("FolioCLI"); process.arguments = arguments + (useInputFile ? ["--input", inputURL.path] : [])
    process.standardInput = source; process.standardOutput = output; process.standardError = errors
    try process.run()
    do {
      while process.isRunning { try await Task.sleep(for: .milliseconds(20)) }
      process.waitUntilExit()
    } catch {
      if process.isRunning { process.terminate(); process.waitUntilExit() }
      throw error
    }
    let bytes = try Data(contentsOf: outputURL)
    let diagnostic = String(decoding: try Data(contentsOf: errorURL), as: UTF8.self)
    try #require(!bytes.isEmpty, "CLI returned no JSON: \(diagnostic)")
    return (process.terminationStatus, try MCPJSONValue.parse(bytes))
  }

  private func call(_ client: MCPClient, _ name: String, _ arguments: [String: MCPJSONValue] = [:]
  ) async throws -> [String: MCPJSONValue] {
    let result = try await client.callTool(MCPCallToolParams(name: name, arguments: arguments))
    try #require(!result.isError, "\(name): \(result.structuredContent?.objectValue?["error"]?.objectValue?["message"]?.stringValue ?? "tool execution failed")")
    #expect(result.resultType == .complete)
    let text = try #require(result.content.compactMap { block -> String? in
      if case .text(let content) = block { return content.text }
      return nil
    }.first)
    #expect(try MCPJSONValue.parse(text) == result.structuredContent)
    return try #require(result.structuredContent?.objectValue)
  }

  private func save(_ client: MCPClient, _ arguments: [String: MCPJSONValue]) async throws -> String {
    let prepared = try await call(client, "folio_prepare", arguments)
    let id = try #require(prepared["planID"]?.stringValue)
    let executed = try await call(client, "folio_execute", ["planID": .string(id)])
    #expect(executed["status"] == .string("committed"))
    return id
  }

  private func find(_ client: MCPClient, _ name: String) async throws -> MCPJSONValue {
    let found = try await call(client, "folio_find", ["query": .string(name)])
    let rows = try #require(found["nodes"]?.arrayValue)
    #expect(rows.count == 1)
    return try #require(rows.first?.objectValue?["reference"])
  }
}

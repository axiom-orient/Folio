import Foundation
import MCP
import Testing
@testable import FolioMCPConnection

@Suite(.serialized) struct FolioMCPTLSConnectionTests {
  @Test(.timeLimit(.minutes(2))) func sdkClientDiscoversCallsAndCancelsOverActualEncryptedLoopback() async throws {
    let probe = TLSProbe()
    let profile = try FolioMCPPairingProfile.generate()
    // Near-limit 4 MiB payloads pass through several debug JSON codecs. Keep
    // bounded deadlines below the production idle default without treating an
    // eight-second codec budget as an authentication or transport contract.
    let configuration = try FolioMCPConnectionConfiguration(handshakeTimeout: .seconds(3),
      idleTimeout: .seconds(30), advertisesBonjour: false, listensOnLoopback: true)
    let server = try FolioMCPConnectionServer(server: makeServer(probe), profile: profile, configuration: configuration)
    let bound = try await server.start()
    let remote = try profile.withDirectEndpoint(host: "127.0.0.1", port: bound.port)
    let transport = try FolioMCPRemoteTransport(profile: remote, configuration: configuration)
    do {
      let client = try MCPClient(transport: transport, configuration: .init(
        implementation: MCPImplementation(name: "Folio TLS test", version: "1"), capabilities: MCPClientCapabilities(), requestTimeout: .seconds(45),
        metadataExtensions: ["folio.test": .string("preserved")]))
      let discovery = try await client.discover()
      #expect(discovery.supportedVersions == [MCPProtocolVersion.current.rawValue])
      #expect(try await client.listTools().tools.map(\.name).contains("echo"))
      let result = try await client.callTool(MCPCallToolParams(name: "echo", arguments: ["text": .string("암호화된 왕복")]),
        progress: { update in
          if let progress = update.progress.doubleValue {
            try await Task.sleep(for: .milliseconds(1))
            await probe.progressed(progress)
          }
        })
      #expect(!result.isError)
      #expect(result.content == [.text(MCPTextContent(text: "암호화된 왕복"))])
      #expect(await probe.metadataPreserved)
      #expect(await probe.progress == (0..<64).map(Double.init))

      // Exercise both directions past the old 128 KiB push buffer and close to
      // the configured frame limit without counting JSON envelope bytes as text.
      for byteCount in [256 * 1_024, configuration.maximumFrameBytes - 2_048] {
        let text = String(repeating: "x", count: byteCount)
        let large = try await client.callTool(MCPCallToolParams(name: "echo", arguments: ["text": .string(text)]))
        #expect(!large.isError)
        #expect(large.content == [.text(MCPTextContent(text: text))])
        print("TLS_ROUNDTRIP_BYTES", byteCount)
      }

      let waiting = Task { try await client.callTool(MCPCallToolParams(name: "wait")) }
      try await eventually { await probe.started == 1 }
      waiting.cancel()
      if case .success = await waiting.result { Issue.record("Cancelled TLS request unexpectedly succeeded.") }
      try await eventually { await probe.cancelled == 1 }
      // Cancellation ends this request channel, not the reusable client or listener.
      #expect(try await client.listTools().tools.count == 2)

      let stopped = Task { try await client.callTool(MCPCallToolParams(name: "wait")) }
      try await eventually { await probe.started == 2 }
      await server.stop()
      if case .success = await stopped.result { Issue.record("Server stop left an RPC running.") }
      try await eventually { await probe.cancelled == 2 }
      #expect(await server.activeConnectionCount == 0)
    } catch {
      await transport.close(); await server.stop(); throw error
    }
    await transport.close(); await server.stop()
  }

  @Test(.timeLimit(.minutes(1))) func wrongPSKAndALPNNeverReachTheSDKHandler() async throws {
    let probe = TLSProbe()
    let profile = try FolioMCPPairingProfile.generate()
    let configuration = try FolioMCPConnectionConfiguration(handshakeTimeout: .seconds(2),
      idleTimeout: .seconds(3), advertisesBonjour: false, listensOnLoopback: true)
    let server = try FolioMCPConnectionServer(server: makeServer(probe), profile: profile, configuration: configuration)
    let bound = try await server.start()
    let remote = try profile.withDirectEndpoint(host: "127.0.0.1", port: bound.port)
    do {
      // First prove this listener and endpoint work with the correct pairing material.
      let working = try FolioMCPRemoteTransport(profile: remote, configuration: configuration)
      let client = try MCPClient(transport: working, configuration: .init(implementation: MCPImplementation(name: "TLS positive", version: "1"), capabilities: MCPClientCapabilities()))
      _ = try await client.discover()
      await working.close()
      var badKey = remote.secret; badKey[0] ^= 0xff
      let wrong = try FolioMCPPairingProfile(id: remote.id, secret: badKey, directEndpoint: remote.directEndpoint)
      let rejected = try FolioMCPRemoteTransport(profile: wrong, configuration: configuration)
      let request = try MCPWireRequest(id: MCPRequestID(1), method: "server/discover", params: [:])
      await #expect(throws: FolioMCPConnectionError.self) { try await rejected.open(request) }
      await rejected.close()
      let wrongALPN = FolioMCPNetworkChannel(profile: remote, configuration: configuration, alpn: "unrelated/1")
      await #expect(throws: FolioMCPConnectionError.self) { try await wrongALPN.start() }
      await wrongALPN.close()
      #expect(await probe.toolCalls == 0)
    } catch { await server.stop(); throw error }
    await server.stop()
    #expect(await server.activeConnectionCount == 0)
  }

  @Test func lineBoundaryIsBoundedAndDoesNotRewriteJSONPayload() throws {
    var lines = FolioMCPLineBuffer(maximum: 4)
    #expect(try lines.append(Data("ab\r".utf8)).isEmpty)
    #expect(try lines.append(Data("\ncd\n".utf8)) == [Data("ab".utf8), Data("cd".utf8)])
    try lines.finish()
    _ = try lines.append(Data("1234".utf8))
    #expect(throws: FolioMCPConnectionError.frameTooLarge) { try lines.append(Data("5".utf8)) }
    var partial = FolioMCPLineBuffer(maximum: 10)
    _ = try partial.append(Data("{}".utf8))
    #expect(throws: FolioMCPConnectionError.invalidFrame) { try partial.finish() }
  }

  private func makeServer(_ probe: TLSProbe) throws -> MCPServer {
    var builder = try MCPServerBuilder(implementation: MCPImplementation(name: "Folio TLS fixture", version: "1"))
    let tools = try [MCPTool(name: "echo", inputSchema: ["type": .string("object"),
      "properties": .object(["text": .object(["type": .string("string")])]), "required": .array([.string("text")])]),
      MCPTool(name: "wait", inputSchema: ["type": .string("object")])]
    builder.setToolResolver { name, _ in tools.first { $0.name == name } }
    try builder.register(MCPStandardMethods.listTools) { _, _ in MCPListToolsResult(tools: tools) }
    try builder.register(MCPStandardMethods.callTool) { params, context in
      await probe.called(metadata: context.metadata.extensions["folio.test"] == .string("preserved"))
      if params.name == "wait" {
        await probe.entered()
        do { try await Task.sleep(for: .seconds(30)) }
        catch { await probe.wasCancelled(); throw error }
      }
      for index in 0..<64 { try await context.progress?.report(progress: Double(index), total: 64) }
      return try MCPCallToolResult(content: [.text(MCPTextContent(text: params.arguments["text"]?.stringValue ?? ""))])
    }
    return try builder.build()
  }

  private func eventually(_ condition: @escaping @Sendable () async -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(5)
    while !(await condition()), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
    #expect(await condition())
  }
}

private actor TLSProbe {
  var started = 0
  var cancelled = 0
  var toolCalls = 0
  var metadataPreserved = false
  var progress: [Double] = []
  func entered() { started += 1 }
  func wasCancelled() { cancelled += 1 }
  func called(metadata: Bool) { toolCalls += 1; metadataPreserved = metadataPreserved || metadata }
  func progressed(_ value: Double) { progress.append(value) }
}

import Foundation
import MCP
import MCPStdioServer
import Network

/// TLS 1.2 PSK + folio-mcp/1 JSONL. This is a custom MCP binding, not HTTP.
public actor FolioMCPConnectionServer {
  private let server: MCPServer
  private let profile: FolioMCPPairingProfile
  private let configuration: FolioMCPConnectionConfiguration
  private let queue = DispatchQueue(label: "Folio.MCP.Listener", qos: .userInitiated)
  private var listener: NWListener?
  private var token: UUID?
  private var startup: CheckedContinuation<FolioMCPConnectionInfo, any Error>?
  private var info: FolioMCPConnectionInfo?
  private var connections: [UUID: Task<Void, Never>] = [:]
  private var stopping = false
  private var stopWaiters: [CheckedContinuation<Void, Never>] = []

  public init(server: MCPServer, profile: FolioMCPPairingProfile,
    configuration: FolioMCPConnectionConfiguration = .default) throws {
    self.server = server; self.profile = try profile.validated(); self.configuration = configuration
  }

  public var activeConnectionCount: Int { connections.count }

  public func start() async throws -> FolioMCPConnectionInfo {
    try Task.checkCancellation()
    guard !stopping else { throw FolioMCPConnectionError.closed }
    if let info { return info }
    guard listener == nil else { throw FolioMCPConnectionError.connectionFailed }
    let parameters = FolioMCPTLS.parameters(profile: profile)
    if configuration.listensOnLoopback {
      parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1",
        port: configuration.port == 0 ? .any : .init(rawValue: configuration.port)!)
    }
    let value = try NWListener(using: parameters,
      on: configuration.port == 0 ? .any : .init(rawValue: configuration.port)!)
    let generation = UUID(); token = generation; listener = value
    if configuration.advertisesBonjour {
      value.service = .init(name: profile.serviceName, type: FolioMCPTLS.serviceType, domain: "local.")
    }
    value.stateUpdateHandler = { [weak self] state in Task { await self?.listenerChanged(state, token: generation) } }
    value.newConnectionHandler = { [weak self] connection in
      guard let self else { connection.cancel(); return }
      Task { await self.accept(connection, token: generation) }
    }
    let timeout = configuration.handshakeTimeout
    let deadline = Task { [weak self] in
      do { try await Task.sleep(for: timeout); await self?.listenerTimedOut(token: generation) }
      catch { }
    }
    defer { deadline.cancel() }
    do {
      let result = try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FolioMCPConnectionInfo, any Error>) in
          startup = continuation; value.start(queue: queue)
        }
      } onCancel: { value.cancel() }
      try Task.checkCancellation()
      return result
    } catch {
      if Task.isCancelled { await stop(); throw CancellationError() }
      throw error
    }
  }

  /// The app revokes its Core admission first, then awaits this drain before releasing source access.
  public func stop() async {
    if stopping { await withCheckedContinuation { stopWaiters.append($0) }; return }
    stopping = true
    token = nil; listener?.cancel(); listener = nil; info = nil
    startup?.resume(throwing: FolioMCPConnectionError.closed); startup = nil
    let active = Array(connections.values)
    for task in active { task.cancel() }
    for task in active { await task.value }
    connections = [:]; stopping = false
    let waiters = stopWaiters; stopWaiters = []
    for waiter in waiters { waiter.resume() }
  }

  private func listenerChanged(_ state: NWListener.State, token generation: UUID) {
    guard token == generation else { return }
    switch state {
    case .ready:
      guard let port = listener?.port else { listenerTimedOut(token: generation); return }
      let value = FolioMCPConnectionInfo(profileID: profile.id, serviceName: profile.serviceName, port: port.rawValue)
      info = value; startup?.resume(returning: value); startup = nil
    case .failed, .cancelled:
      listener?.cancel(); listener = nil; info = nil; token = nil
      startup?.resume(throwing: FolioMCPConnectionError.connectionFailed); startup = nil
      for task in connections.values { task.cancel() }
    default: break
    }
  }

  private func listenerTimedOut(token generation: UUID) {
    guard token == generation, info == nil else { return }
    listener?.cancel(); listener = nil; token = nil
    startup?.resume(throwing: FolioMCPConnectionError.timeout); startup = nil
  }

  private func accept(_ connection: NWConnection, token generation: UUID) {
    guard token == generation, !stopping, connections.count < configuration.maximumConnections else {
      connection.cancel(); return
    }
    let id = UUID(), configuration = configuration, server = server
    connections[id] = Task {
      let channel = FolioMCPNetworkChannel(connection: connection, configuration: configuration)
      do {
        try await channel.start()
        try await FolioMCPPipeBridge.run(server: server, channel: channel, configuration: configuration)
      } catch { }
      await channel.close()
      self.retired(id)
    }
  }

  private func retired(_ id: UUID) { connections.removeValue(forKey: id) }
}

private enum FolioMCPPipeBridge {
  enum End: Sendable, Equatable { case input, output, runner }

  static func run(server: MCPServer, channel: FolioMCPNetworkChannel,
    configuration: FolioMCPConnectionConfiguration) async throws {
    let input = Pipe(), output = Pipe()
    let inputRead = input.fileHandleForReading, inputWrite = input.fileHandleForWriting
    let outputRead = output.fileHandleForReading, outputWrite = output.fileHandleForWriting
    let inputIO = try FolioMCPDescriptorIO(handle: inputWrite)
    let outputIO = try FolioMCPDescriptorIO(handle: outputRead)
    defer {
      inputIO.close(); outputIO.close()
      // Keep both original read ends open until SDK writes have drained. No
      // process-wide SIGPIPE policy is changed by this library or its iOS host.
      try? inputRead.close(); try? inputWrite.close(); try? outputRead.close(); try? outputWrite.close()
    }
    let limits = MCPJSONLimits(maximumDocumentBytes: configuration.maximumFrameBytes, maximumDepth: 64,
      maximumStringBytes: configuration.maximumFrameBytes, maximumContainerElements: 65_536)
    let window = FolioMCPRequestWindow(maximum: configuration.maximumConnections, limits: limits)
    let runner = MCPStdioServerRunner(server: server, configuration: .init(input: inputRead,
      output: outputWrite, errorOutput: .nullDevice,
      limits: try .init(maximumFrameBytes: configuration.maximumFrameBytes, jsonLimits: limits), ignoresSIGPIPE: false))

    try await withTaskCancellationHandler {
      try await withThrowingTaskGroup(of: End.self) { group in
        group.addTask {
          defer { inputIO.close(); try? inputWrite.close() }
          var framer = FolioMCPLineBuffer(maximum: configuration.maximumFrameBytes)
          while true {
            let chunk = try await channel.receive()
            for frame in try framer.append(chunk.data) {
              try await window.accept(frame)
              try await inputIO.write(frame + Data([10]))
            }
            if chunk.ended { try framer.finish(); return .input }
          }
        }
        group.addTask {
          var framer = FolioMCPLineBuffer(maximum: configuration.maximumFrameBytes)
          for try await chunk in outputIO.chunks() {
            for frame in try framer.append(chunk) {
              await window.finished(frame)
              try await channel.send(frame + Data([10]))
            }
          }
          try framer.finish(); try await channel.finishSending()
          return .output
        }
        group.addTask {
          defer { try? outputWrite.close() }
          try await runner.run()
          return .runner
        }
        do {
          while let end = try await group.next() {
            if end == .runner { inputIO.close(); try? inputWrite.close() }
            if end == .output {
              await channel.close(); inputIO.close(); try? inputWrite.close(); group.cancelAll(); break
            }
          }
        } catch {
          await channel.close(); inputIO.close(); outputIO.close(); try? inputWrite.close()
          group.cancelAll(); throw error
        }
      }
    } onCancel: {
      channel.connection.cancel(); inputIO.close(); outputIO.close(); try? inputWrite.close()
    }
  }
}

/// Bounds multiplexing without replacing SDK request handling. Cancelled IDs
/// remain reserved until the channel ends or a terminal frame is observed.
private actor FolioMCPRequestWindow {
  let maximum: Int
  let limits: MCPJSONLimits
  var requests = Set<MCPRequestID>()
  init(maximum: Int, limits: MCPJSONLimits) { self.maximum = maximum; self.limits = limits }
  func accept(_ data: Data) throws {
    guard let message = try? MCPWireMessage.decode(data, limits: limits), case .request(let request) = message else { return }
    guard !requests.contains(request.id), requests.count < maximum else { throw FolioMCPConnectionError.tooManyConnections }
    requests.insert(request.id)
  }
  func finished(_ data: Data) {
    guard let message = try? MCPWireMessage.decode(data, limits: limits) else { return }
    switch message {
    case .result(let result): requests.remove(result.id)
    case .error(let error): if let id = error.id { requests.remove(id) }
    default: break
    }
  }
}

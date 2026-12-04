import Foundation
import MCP

/// Each SDK request opens its own authenticated connection. No MCP metadata is rewritten.
public actor FolioMCPRemoteTransport: MCPClientTransport {
  public nonisolated let endpointIdentity: String
  private let profile: FolioMCPPairingProfile
  private let configuration: FolioMCPConnectionConfiguration
  private var exchanges: [UUID: FolioMCPRemoteExchange] = [:]
  private var relays: [UUID: FolioMCPNetworkChannel] = [:]

  public init(profile: FolioMCPPairingProfile, configuration: FolioMCPConnectionConfiguration = .default) throws {
    self.profile = try profile.validated(); self.configuration = configuration
    endpointIdentity = "folio-tls-psk:" + profile.id.uuidString.lowercased()
  }

  public func open(_ request: MCPWireRequest) async throws -> MCPClientExchange {
    guard exchanges.count + relays.count < configuration.maximumConnections else { throw FolioMCPConnectionError.tooManyConnections }
    let id = UUID()
    let channel = FolioMCPNetworkChannel(profile: profile, configuration: configuration)
    let exchange = FolioMCPRemoteExchange(request: request, channel: channel, configuration: configuration) { [weak self] in
      await self?.retired(id)
    }
    exchanges[id] = exchange
    do { return try await exchange.start() }
    catch { exchanges.removeValue(forKey: id); await channel.close(); throw error }
  }

  public func close() async {
    let active = Array(exchanges.values), channels = Array(relays.values)
    for exchange in active { await exchange.cancel(reason: "transport closed") }
    for channel in channels { await channel.close() }
    exchanges = [:]; relays = [:]
  }

  /// A Mac host may relay stdio over one encrypted byte stream. The executable
  /// owns its stdio SIGPIPE policy; this library never installs a process signal handler.
  public func relay(input: FileHandle, output: FileHandle) async throws {
    guard exchanges.count + relays.count < configuration.maximumConnections else { throw FolioMCPConnectionError.tooManyConnections }
    let id = UUID(), channel = FolioMCPNetworkChannel(profile: profile, configuration: configuration)
    relays[id] = channel
    defer { relays.removeValue(forKey: id) }
    let source = try FolioMCPDescriptorIO(handle: input), destination = try FolioMCPDescriptorIO(handle: output)
    defer { source.close(); destination.close() }
    do {
      try await channel.start()
      try await withTaskCancellationHandler {
        try await withThrowingTaskGroup(of: Bool.self) { group in
          group.addTask {
            var frames = FolioMCPLineBuffer(maximum: self.configuration.maximumFrameBytes)
            for try await chunk in source.chunks() {
              for frame in try frames.append(chunk) { try await channel.send(frame + Data([10])) }
            }
            try frames.finish(); try await channel.finishSending()
            return false
          }
          group.addTask {
            var frames = FolioMCPLineBuffer(maximum: self.configuration.maximumFrameBytes)
            while true {
              let chunk = try await channel.receive()
              for frame in try frames.append(chunk.data) { try await destination.write(frame + Data([10])) }
              if chunk.ended { try frames.finish(); return true }
            }
          }
          do {
            while let remoteEnded = try await group.next() {
              if remoteEnded { source.close(); group.cancelAll(); break }
            }
          } catch {
            source.close(); destination.close(); await channel.close(); group.cancelAll(); throw error
          }
        }
      } onCancel: { source.close(); destination.close(); channel.connection.cancel() }
      await channel.close()
    } catch { await channel.close(); throw error }
  }

  private func retired(_ id: UUID) { exchanges.removeValue(forKey: id) }
}

private actor FolioMCPRemoteExchange {
  let request: MCPWireRequest
  let channel: FolioMCPNetworkChannel
  let configuration: FolioMCPConnectionConfiguration
  let finished: @Sendable () async -> Void
  var buffer: FolioMCPLineBuffer
  var pendingFrames: [Data] = []
  var pendingIndex = 0
  var inputEnded = false
  var reading = false
  var terminal = false
  var requestSent = false

  init(request: MCPWireRequest, channel: FolioMCPNetworkChannel, configuration: FolioMCPConnectionConfiguration,
    finished: @escaping @Sendable () async -> Void) {
    self.request = request; self.channel = channel; self.configuration = configuration; self.finished = finished
    buffer = FolioMCPLineBuffer(maximum: configuration.maximumFrameBytes)
  }

  func start() async throws -> MCPClientExchange {
    try await channel.start()
    let encoded = try MCPWireMessage.request(request).encoded(limits: limits)
    guard encoded.count <= configuration.maximumFrameBytes else { throw FolioMCPConnectionError.frameTooLarge }
    try await channel.send(encoded + Data([10]))
    guard !terminal else { throw CancellationError() }
    requestSent = true
    // The SDK requests the next frame after processing the previous one. Pull
    // from TLS at that point, rather than dropping valid progress bursts when
    // a bounded push-stream happens to fill while its callback is suspended.
    let frames = AsyncThrowingStream<MCPWireMessage, any Error>(unfolding: { [self] in
      try await withTaskCancellationHandler {
        try Task.checkCancellation()
        // Keep I/O alive long enough for cancel() to send the SDK notification.
        let read = Task { try await self.nextFrame() }
        return try await read.value
      } onCancel: { Task { await self.cancel(reason: "consumer stopped") } }
    })
    return MCPClientExchange(frames: frames, cancel: { [weak self] reason in await self?.cancel(reason: reason) })
  }

  func cancel(reason: String?) async {
    guard !terminal else { return }
    terminal = true
    let safeReason = reason.flatMap { $0.utf8.count <= 8_192 ? $0 : nil }
    if requestSent, let notification = try? MCPWireNotification(method: "notifications/cancelled",
      params: MCPCancelledParams(requestID: request.id, reason: safeReason).json.objectValue ?? [:]),
      let data = try? MCPWireMessage.notification(notification).encoded(limits: limits) {
      // A fresh unstructured cleanup task can send the cancellation even when
      // the SDK invokes this hook from an already-cancelled request task.
      let sending = Task { try await channel.send(data + Data([10]), timeout: .seconds(1)) }
      _ = try? await sending.value
    }
    await channel.close()
    await finished()
  }

  private var limits: MCPJSONLimits {
    MCPJSONLimits(maximumDocumentBytes: configuration.maximumFrameBytes, maximumDepth: 64,
      maximumStringBytes: configuration.maximumFrameBytes, maximumContainerElements: 65_536)
  }

  private func nextFrame() async throws -> MCPWireMessage? {
    guard !terminal else { return nil }
    guard !reading else { throw FolioMCPConnectionError.invalidFrame }
    reading = true
    defer { reading = false }
    do {
      while !terminal {
        if pendingIndex < pendingFrames.count {
          let data = pendingFrames[pendingIndex]; pendingIndex += 1
          let frame = try MCPWireMessage.decode(data, limits: limits)
          switch frame {
          case .result, .error: await finish()
          case .notification(let notification):
            if notification.method == "notifications/cancelled",
              let params = try? MCPCancelledParams(json: .object(notification.params)), params.requestID == request.id {
              await finish()
            }
          case .request: break
          }
          return frame
        }
        pendingFrames = []; pendingIndex = 0
        if inputEnded {
          try buffer.finish()
          throw FolioMCPConnectionError.closed
        }
        let chunk = try await channel.receive()
        pendingFrames = try buffer.append(chunk.data)
        inputEnded = chunk.ended
      }
      return nil
    } catch { await finish(); throw error }
  }

  private func finish() async {
    guard !terminal else { return }
    terminal = true; pendingFrames = []; pendingIndex = 0
    await channel.close(); await finished()
  }
}

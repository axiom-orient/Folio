import Foundation
import Darwin
import Network
import Security

enum FolioMCPTLS {
  static let alpn = "folio-mcp/1"
  static let serviceType = "_folio-mcp._tcp"

  static func parameters(profile: FolioMCPPairingProfile, alpn: String = Self.alpn) -> NWParameters {
    let options = NWProtocolTLS.Options()
    let security = options.securityProtocolOptions
    let key = profile.secret.withUnsafeBytes { DispatchData(bytes: $0) }
    let identity = Data((Self.alpn + ":" + profile.id.uuidString.lowercased()).utf8)
      .withUnsafeBytes { DispatchData(bytes: $0) }
    sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
    sec_protocol_options_add_pre_shared_key(security, key as __DispatchData, identity as __DispatchData)
    sec_protocol_options_add_tls_application_protocol(security, alpn)
    sec_protocol_options_append_tls_ciphersuite(security, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
    let tcp = NWProtocolTCP.Options()
    tcp.enableKeepalive = true; tcp.keepaliveIdle = 15
    let parameters = NWParameters(tls: options, tcp: tcp)
    parameters.includePeerToPeer = true
    return parameters
  }

  static func endpoint(_ profile: FolioMCPPairingProfile) -> NWEndpoint {
    if let direct = profile.directEndpoint {
      return .hostPort(host: .init(direct.host), port: .init(rawValue: direct.port)!)
    }
    return .service(name: profile.serviceName, type: serviceType, domain: "local.", interface: nil)
  }

  private static func negotiatedProtocol(_ metadata: sec_protocol_metadata_t) -> String? {
    #if os(iOS)
    guard #available(iOS 18.5, *) else {
      // The earlier API lends the string for the lifetime of the metadata.
      return withExtendedLifetime(metadata) {
        sec_protocol_metadata_get_negotiated_protocol(metadata).map { String(cString: $0) }
      }
    }
    #endif
    guard let name = sec_protocol_metadata_copy_negotiated_protocol(metadata) else { return nil }
    defer { free(UnsafeMutableRawPointer(mutating: name)) }
    return String(cString: name)
  }

  static func isAuthenticated(_ connection: NWConnection, alpn: String) -> Bool {
    guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
      negotiatedProtocol(tls.securityProtocolMetadata) == alpn,
      sec_protocol_metadata_get_negotiated_tls_protocol_version(tls.securityProtocolMetadata) == .TLSv12,
      sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata).rawValue == UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256) else { return false }
    return true
  }
}

/// One authenticated byte channel. Network.framework owns TLS and TCP framing.
actor FolioMCPNetworkChannel {
  nonisolated let connection: NWConnection
  private let configuration: FolioMCPConnectionConfiguration
  private let alpn: String
  private let queue = DispatchQueue(label: "Folio.MCP.TLS", qos: .userInitiated)
  private var started = false
  private var ready = false
  private var terminal: FolioMCPConnectionError?
  private var waiters: [CheckedContinuation<Void, any Error>] = []

  init(connection: NWConnection, configuration: FolioMCPConnectionConfiguration, alpn: String = FolioMCPTLS.alpn) {
    self.connection = connection; self.configuration = configuration; self.alpn = alpn
  }

  init(profile: FolioMCPPairingProfile, configuration: FolioMCPConnectionConfiguration, alpn: String = FolioMCPTLS.alpn) {
    connection = NWConnection(to: FolioMCPTLS.endpoint(profile), using: FolioMCPTLS.parameters(profile: profile, alpn: alpn))
    self.configuration = configuration; self.alpn = alpn
  }

  func start() async throws {
    try Task.checkCancellation()
    if let terminal { throw terminal }
    if ready { return }
    if !started {
      started = true
      connection.stateUpdateHandler = { [weak self] state in Task { await self?.changed(state) } }
      connection.start(queue: queue)
    }
    let deadline = timeout(after: configuration.handshakeTimeout)
    defer { deadline.cancel() }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        if let terminal { continuation.resume(throwing: terminal) }
        else if ready { continuation.resume() }
        else { waiters.append(continuation) }
      }
    } onCancel: { self.connection.cancel() }
    try Task.checkCancellation()
  }

  func send(_ data: Data, timeout duration: Duration? = nil) async throws {
    try Task.checkCancellation()
    if !ready { try await start() }
    if let terminal { throw terminal }
    let deadline = timeout(after: duration ?? configuration.idleTimeout)
    defer { deadline.cancel() }
    do {
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
          connection.send(content: data, completion: .contentProcessed { error in
            if error != nil { continuation.resume(throwing: FolioMCPConnectionError.connectionFailed) }
            else { continuation.resume() }
          })
        }
      } onCancel: { connection.cancel() }
    } catch {
      if let terminal { throw terminal }
      if Task.isCancelled { throw CancellationError() }
      throw error
    }
  }

  func receive() async throws -> (data: Data, ended: Bool) {
    try Task.checkCancellation()
    if !ready { try await start() }
    if let terminal { throw terminal }
    let deadline = timeout(after: configuration.idleTimeout)
    defer { deadline.cancel() }
    do {
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, ended, error in
            if error != nil { continuation.resume(throwing: FolioMCPConnectionError.connectionFailed) }
            else { continuation.resume(returning: (data ?? Data(), ended)) }
          }
        }
      } onCancel: { connection.cancel() }
    } catch {
      if let terminal { throw terminal }
      if Task.isCancelled { throw CancellationError() }
      throw error
    }
  }

  func finishSending() async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
      connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
        if error != nil { continuation.resume(throwing: FolioMCPConnectionError.connectionFailed) }
        else { continuation.resume() }
      })
    }
  }

  func close() { fail(.closed) }

  private func changed(_ state: NWConnection.State) {
    switch state {
    case .ready:
      guard terminal == nil else { return }
      guard FolioMCPTLS.isAuthenticated(connection, alpn: alpn) else { fail(.wrongProtocol); return }
      ready = true
      let pending = waiters; waiters = []
      for waiter in pending { waiter.resume() }
    case .failed: fail(.connectionFailed)
    case .cancelled: fail(.closed)
    default: break
    }
  }

  private func fail(_ error: FolioMCPConnectionError) {
    guard terminal == nil else { return }
    terminal = error; ready = false
    let pending = waiters; waiters = []
    for waiter in pending { waiter.resume(throwing: error) }
    connection.cancel()
  }

  private func timeout(after duration: Duration) -> Task<Void, Never> {
    Task { [weak self] in
      do { try await Task.sleep(for: duration); await self?.fail(.timeout) }
      catch { }
    }
  }
}

/// Only the line boundary is adapted. MCP's public wire codec validates messages.
struct FolioMCPLineBuffer: Sendable {
  private var bytes = Data()
  private var carriageReturn = false
  let maximum: Int

  mutating func append(_ data: Data) throws -> [Data] {
    var frames: [Data] = []
    for byte in data {
      if carriageReturn {
        guard byte == 10 else { throw FolioMCPConnectionError.invalidFrame }
        carriageReturn = false
        if !bytes.isEmpty { frames.append(bytes); bytes = Data() }
      } else if byte == 13 { carriageReturn = true }
      else if byte == 10 {
        if !bytes.isEmpty { frames.append(bytes); bytes = Data() }
      } else {
        guard bytes.count < maximum else { throw FolioMCPConnectionError.frameTooLarge }
        bytes.append(byte)
      }
    }
    return frames
  }

  func finish() throws {
    guard bytes.isEmpty && !carriageReturn else { throw FolioMCPConnectionError.invalidFrame }
  }
}

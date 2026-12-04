import Foundation
import MCP
import Security

public struct FolioMCPDirectEndpoint: Codable, Hashable, Sendable {
  public let host: String
  public let port: UInt16
  public init(host: String, port: UInt16) { self.host = host; self.port = port }
}

/// A private bearer secret for this custom TLS binding, not a grant of domain authority.
public struct FolioMCPPairingProfile: Codable, Hashable, Sendable {
  public let version: Int
  public let id: UUID
  public let serviceName: String
  public let secret: Data
  public let directEndpoint: FolioMCPDirectEndpoint?

  public init(id: UUID = UUID(), secret: Data, directEndpoint: FolioMCPDirectEndpoint? = nil) throws {
    version = 1; self.id = id; serviceName = Self.serviceName(id)
    self.secret = secret; self.directEndpoint = directEndpoint
    _ = try validated()
  }

  public static func generate() throws -> Self {
    var secret = Data(count: 32)
    let result = secret.withUnsafeMutableBytes { buffer in
      SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
    }
    guard result == errSecSuccess else { throw FolioMCPConnectionError.randomUnavailable }
    return try .init(secret: secret)
  }

  public func validated() throws -> Self {
    guard version == 1, serviceName == Self.serviceName(id), secret.count == 32 else {
      throw FolioMCPConnectionError.invalidProfile
    }
    if let endpoint = directEndpoint {
      guard !endpoint.host.isEmpty, endpoint.host.utf8.count <= 253, endpoint.port != 0,
        !endpoint.host.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "\\" }),
        !endpoint.host.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
        throw FolioMCPConnectionError.invalidProfile
      }
    }
    return self
  }

  public func withDirectEndpoint(host: String, port: UInt16) throws -> Self {
    try .init(id: id, secret: secret, directEndpoint: .init(host: host, port: port))
  }

  private static func serviceName(_ id: UUID) -> String { "Folio-" + id.uuidString.lowercased() }
  private enum CodingKeys: String, CodingKey { case version, id, serviceName, secret, directEndpoint }
  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    version = try c.decode(Int.self, forKey: .version); id = try c.decode(UUID.self, forKey: .id)
    serviceName = try c.decode(String.self, forKey: .serviceName); secret = try c.decode(Data.self, forKey: .secret)
    directEndpoint = try c.decodeIfPresent(FolioMCPDirectEndpoint.self, forKey: .directEndpoint)
    _ = try validated()
  }
}

public struct FolioMCPConnectionConfiguration: Sendable {
  public let maximumFrameBytes: Int
  public let maximumConnections: Int
  public let handshakeTimeout: Duration
  public let idleTimeout: Duration
  public let port: UInt16
  public let advertisesBonjour: Bool
  public let listensOnLoopback: Bool

  public init(maximumFrameBytes: Int = 4 * 1024 * 1024, maximumConnections: Int = 8,
    handshakeTimeout: Duration = .seconds(10), idleTimeout: Duration = .seconds(60),
    port: UInt16 = 0, advertisesBonjour: Bool = true, listensOnLoopback: Bool = false) throws {
    guard (1_024...4 * 1024 * 1024).contains(maximumFrameBytes), (1...8).contains(maximumConnections),
      handshakeTimeout > .zero, handshakeTimeout <= .seconds(30),
      idleTimeout > .zero, idleTimeout <= .seconds(300) else { throw FolioMCPConnectionError.invalidConfiguration }
    self.maximumFrameBytes = maximumFrameBytes; self.maximumConnections = maximumConnections
    self.handshakeTimeout = handshakeTimeout; self.idleTimeout = idleTimeout
    self.port = port; self.advertisesBonjour = advertisesBonjour
    self.listensOnLoopback = listensOnLoopback
  }

  public static let `default` = try! Self()
}

public struct FolioMCPConnectionInfo: Sendable {
  public let profileID: UUID
  public let serviceName: String
  public let port: UInt16
  public init(profileID: UUID, serviceName: String, port: UInt16) {
    self.profileID = profileID; self.serviceName = serviceName; self.port = port
  }
}

public enum FolioMCPConnectionError: Error, Sendable, Equatable, LocalizedError, MCPClientTransportFailure {
  case invalidProfile, invalidConfiguration, randomUnavailable, connectionFailed, closed, timeout
  case wrongProtocol, frameTooLarge, invalidFrame, tooManyConnections, ioFailure

  public var errorDescription: String? {
    switch self {
    case .invalidProfile: "MCP 연결 프로필을 확인해 주세요."
    case .invalidConfiguration: "MCP 연결의 처리 한도를 확인해 주세요."
    case .randomUnavailable: "새 연결 키를 만들 수 없습니다."
    case .connectionFailed: "암호화된 MCP 연결을 열지 못했습니다."
    case .closed: "MCP 연결이 닫혔습니다."
    case .timeout: "MCP 연결 대기 시간을 넘었습니다."
    case .wrongProtocol: "상대 앱이 Folio MCP 연결 프로토콜을 지원하지 않습니다."
    case .frameTooLarge: "MCP 메시지가 연결의 크기 한도를 넘었습니다."
    case .invalidFrame: "MCP 메시지의 줄 형식이 올바르지 않습니다."
    case .tooManyConnections: "MCP 연결 수가 처리 한도에 도달했습니다."
    case .ioFailure: "MCP 연결 데이터를 전달하지 못했습니다."
    }
  }
}

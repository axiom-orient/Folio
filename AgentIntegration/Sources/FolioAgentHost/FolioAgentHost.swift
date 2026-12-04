#if os(macOS)
import Foundation
import FolioCore
import FolioOCR
import FolioSemanticModels

package enum FolioAgentError: Error, LocalizedError {
  case usage(String)
  case unavailable(String)
  package var errorDescription: String? {
    switch self { case .usage(let text), .unavailable(let text): text }
  }
  package var code: String {
    switch self { case .usage: "invalidInput"; case .unavailable: "unavailable" }
  }
}

/// Shared Mac launch authority. A command cannot replace any of these values.
package struct FolioHostOptions: Sendable {
  package var workspace: URL?
  package var stateDirectory: URL?
  package private(set) var iCloudContainer: String?
  package private(set) var allowsWrites = false

  package init() {}

  package mutating func consume(_ arguments: [String], offset: inout Int) throws -> Bool {
    let flag = arguments[offset]
    switch flag {
    case "--workspace", "--state-directory":
      guard offset + 1 < arguments.count, arguments[offset + 1].hasPrefix("/"), !arguments[offset + 1].utf8.contains(0) else {
        throw FolioAgentError.usage("\(flag)에는 절대 경로가 필요합니다.")
      }
      let value = URL(fileURLWithPath: arguments[offset + 1], isDirectory: true)
      if flag == "--workspace" {
        guard workspace == nil else { throw FolioAgentError.usage("--workspace는 한 번만 지정하세요.") }
        workspace = value
      } else {
        guard stateDirectory == nil else { throw FolioAgentError.usage("--state-directory는 한 번만 지정하세요.") }
        stateDirectory = value
      }
      offset += 2
    case "--allow-writes":
      guard !allowsWrites else { throw FolioAgentError.usage("--allow-writes는 한 번만 지정하세요.") }
      allowsWrites = true; offset += 1
    case "--icloud-container":
      guard iCloudContainer == nil, offset + 1 < arguments.count else {
        throw FolioAgentError.usage("--icloud-container에 컨테이너 ID 하나를 지정하세요.")
      }
      let value = arguments[offset + 1]
      guard value.hasPrefix("iCloud."), value.utf8.count <= 512,
        !value.contains(where: { $0.isWhitespace || $0.isNewline || $0 == "/" || $0 == "\\" }), !value.utf8.contains(0) else {
        throw FolioAgentError.usage("iCloud 컨테이너 ID를 확인하세요.")
      }
      iCloudContainer = value; offset += 2
    default: return false
    }
    return true
  }

  package func sourceRoot() throws -> URL {
    guard let workspace else { throw FolioAgentError.usage("--workspace에 연결할 자료함의 절대 경로를 지정하세요.") }
    return workspace
  }

  package static func server(_ arguments: [String]) throws -> Self? {
    if arguments == ["--help"] || arguments == ["-h"] { return nil }
    var options = Self(), offset = 0
    while offset < arguments.count {
      guard try options.consume(arguments, offset: &offset) else { throw FolioAgentError.usage("지원하지 않는 서버 인수입니다.") }
    }
    _ = try options.sourceRoot()
    return options
  }
}

package enum FolioAgentRole: Equatable { case cli, mcp }

@MainActor package enum FolioAgentHostFactory {
  package static func make(options: FolioHostOptions, role: FolioAgentRole) throws -> FolioCommandHost {
    let namespace = role == .cli ? "com.folio.cli" : "com.folio.mcp"
    let state = options.stateDirectory ?? FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/FolioAgent", isDirectory: true)
    let configuration = try FolioConfiguration(stateDirectory: state, namespace: namespace,
      knowledgeSearchProviders: .init(embedding: MultilingualE5Embedding(), relevance: MultilingualMiniLMRelevance()),
      pdfOCRProvider: FolioPaddleOCR())
    return try FolioCommandHost(configuration: configuration, sourceRoot: options.sourceRoot(),
      access: options.allowsWrites ? .readWrite : .readOnly, producerID: role == .cli ? "folio.cli" : "folio.mcp",
      origin: role == .cli ? .automation : .modelProposal,
      location: options.iCloudContainer.map { .iCloud(containerIdentifier: $0) } ?? .local)
  }

  package static func diagnostic(_ text: String, program: String) {
    try? FileHandle.standardError.write(contentsOf: Data((program + ": " + text + "\n").utf8))
  }
}
#endif

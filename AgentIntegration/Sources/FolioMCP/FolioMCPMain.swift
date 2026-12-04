#if os(macOS)
import Darwin
import Foundation
import FolioAgentHost
import FolioMCPBridge
import FolioMCPConnection
import MCPStdioServer

@main enum FolioMCPMain {
  @MainActor static func main() async {
    do {
      let raw = Array(CommandLine.arguments.dropFirst())
      if raw.first == "--connect" {
        guard raw.count == 2, !raw[1].isEmpty, !raw[1].utf8.contains(0) else {
          throw FolioAgentError.usage("--connect에는 연결 프로필 파일 하나만 지정하세요.")
        }
        let profile = try loadProfile(URL(fileURLWithPath: raw[1]).standardizedFileURL)
        let transport = try FolioMCPRemoteTransport(profile: profile)
        // This executable owns its stdio signal policy. The shared iOS library does not.
        _ = signal(SIGPIPE, SIG_IGN)
        try await transport.relay(input: .standardInput, output: .standardOutput)
        return
      }
      guard let arguments = try FolioHostOptions.server(raw) else {
        print(help)
        return
      }
      try await serve(arguments)
    } catch {
      let message = (error as? FolioAgentError)?.localizedDescription
        ?? (error as? FolioMCPConnectionError)?.localizedDescription
        ?? "자료함 연결을 완료하지 못했습니다. 경로·접근 권한·다른 연결의 사용 상태를 확인하세요."
      FolioAgentHostFactory.diagnostic(message, program: "FolioMCP")
      exit((error as? FolioAgentError)?.code == "invalidInput" ? 2 : 4)
    }
  }

  private static func loadProfile(_ url: URL) throws -> FolioMCPPairingProfile {
    let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { throw FolioAgentError.usage("연결 프로필 파일을 열 수 없습니다.") }
    defer { Darwin.close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= 65_536 else {
      throw FolioAgentError.usage("연결 프로필은 64 KiB 이하의 일반 JSON 파일이어야 합니다.")
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    var bytes = Data()
    while let chunk = try handle.read(upToCount: min(8192, 65_537 - bytes.count)), !chunk.isEmpty {
      bytes.append(chunk)
      guard bytes.count <= 65_536 else { throw FolioAgentError.usage("연결 프로필이 너무 큽니다.") }
    }
    return try JSONDecoder().decode(FolioMCPPairingProfile.self, from: bytes).validated()
  }

  @MainActor private static func serve(_ arguments: FolioHostOptions) async throws {
    let host = try FolioAgentHostFactory.make(options: arguments, role: .mcp)
    try await host.open()
    do {
      let server = try FolioMCPBridge.server(for: host)
      // The runner cancels and drains active requests before returning on EOF.
      try await MCPStdioServerRunner(server: server).run()
      try await host.close()
    } catch {
      try? await host.close()
      throw error
    }
  }

  private static let help = """
  FolioMCP — 개인 온톨로지 도구 연결
  FolioMCP --workspace /절대/자료함/경로 [--allow-writes] [--state-directory /절대/상태/경로]
           [--icloud-container ID]
  FolioMCP --connect /비공개/연결프로필.json

  기본은 읽기 전용입니다. --allow-writes는 연결한 자료함의 변경을 허용합니다.
  MCP 2026-07-28 stdio: server/discover와 요청별 _meta를 사용하는 클라이언트가 필요합니다.
  --connect는 공유한 앱의 TLS-PSK 연결을 중계하며 프로필의 키를 출력하지 않습니다.
  """
}
#endif

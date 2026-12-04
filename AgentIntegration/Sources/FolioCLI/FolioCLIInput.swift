#if os(macOS)
import Darwin
import Foundation
import FolioAgentHost
import FolioCore
import FolioKnowledge

enum FolioCLIInput {
  // Match the MCP SDK's transport ceiling; each domain command applies its own smaller limits.
  static let maximumBytes = 16 * 1024 * 1024

  static func read(_ path: String?) throws -> String {
    if path == nil, isatty(STDIN_FILENO) == 1 { return "{}" }
    let handle: FileHandle
    if let path, path != "-" { handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path)) }
    else { handle = .standardInput }
    defer { if path != nil && path != "-" { try? handle.close() } }
    var bytes = Data()
    while let chunk = try handle.read(upToCount: min(8192, maximumBytes + 1 - bytes.count)), !chunk.isEmpty {
      bytes.append(chunk)
      guard bytes.count <= maximumBytes else { throw FolioAgentError.usage("입력 JSON이 16 MiB를 넘습니다.") }
    }
    guard let text = String(data: bytes, encoding: .utf8) else { throw FolioAgentError.usage("입력은 UTF-8 JSON이어야 합니다.") }
    return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : text
  }

  @MainActor static func granting(_ url: URL?, in json: String, host: FolioCommandHost) throws -> String {
    guard let url else { return json }
    let value: WikiJSONValue
    do { value = try WikiJSONValue.parse(Data(json.utf8)) }
    catch { throw FolioAgentError.usage("입력은 중복 key가 없는 유효한 JSON이어야 합니다.") }
    guard var object = value.objectValue, object["fileID"] == nil else {
      throw FolioAgentError.usage("--file 입력은 JSON 객체에 사용하며 기존 fileID와 함께 지정할 수 없습니다.")
    }
    object["fileID"] = .string(try host.admitInputFile(url))
    return String(decoding: try WikiJSONValue.object(object).encoded(), as: UTF8.self)
  }

  static func requireNewOutput(_ url: URL) throws {
    var info = stat()
    guard lstat(url.path, &info) != 0 else { throw FolioAgentError.usage("--output은 아직 없는 파일을 지정하세요.") }
    guard errno == ENOENT else { throw FolioAgentError.unavailable("내보낼 파일 위치에 접근할 수 없습니다.") }
  }

  @MainActor static func copyArtifact(_ result: FolioKnowledgeToolResult, host: FolioCommandHost, to output: URL) throws {
    guard let object = try WikiJSONValue.parse(Data(result.json.utf8)).objectValue,
      let id = object["artifact"]?.objectValue?["id"]?.stringValue else {
      throw FolioAgentError.usage("이 명령은 내보낼 artifact를 반환하지 않았습니다.")
    }
    let artifact = try host.artifactURL(id: id)
    // Foundation refuses an existing destination; no overwrite or directory merge is requested.
    try FileManager.default.copyItem(at: artifact, to: output)
  }
}
#endif

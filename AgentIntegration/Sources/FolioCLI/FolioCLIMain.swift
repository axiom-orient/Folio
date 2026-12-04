#if os(macOS)
import Darwin
import Foundation
import FolioAgentHost
import FolioCore
import FolioKnowledge

@main enum FolioCLIMain {
  @MainActor static func main() async { exit(await run(Array(CommandLine.arguments.dropFirst()))) }

  @MainActor static func run(_ raw: [String]) async -> Int32 {
    var command = "cli"
    do {
      let arguments = try FolioCLIArguments.parse(raw)
      let catalog = FolioCommandHost.catalogue(access: .readWrite).sorted { $0.name < $1.name }
      command = arguments.command ?? command
      let selected = arguments.command.flatMap { name in catalog.first { $0.name == name } }
      if arguments.command != nil, selected == nil { throw FolioAgentError.usage("알 수 없는 명령입니다. --help로 목록을 확인하세요.") }
      if arguments.help { printHelp(catalog, selected: selected); return 0 }
      if arguments.schema { try printSchema(selected.map { [$0] } ?? catalog, single: selected != nil); return 0 }
      guard let selected else { throw FolioAgentError.usage("실행할 명령을 지정하세요.") }
      if let output = arguments.output {
        guard selected.readOnly else { throw FolioAgentError.usage("--output은 조회·내보내기 명령에만 사용하세요.") }
        try FolioCLIInput.requireNewOutput(output)
      }
      let input = try FolioCLIInput.read(arguments.input)
      let host = try FolioAgentHostFactory.make(options: arguments.host, role: .cli)
      try await host.open()
      do {
        let json = try FolioCLIInput.granting(arguments.selectedFile, in: input, host: host)
        let result = try await host.call(selected.name, argumentsJSON: json)
        if !result.isError, let output = arguments.output { try FolioCLIInput.copyArtifact(result, host: host, to: output) }
        do { try await host.close() }
        catch { FolioAgentHostFactory.diagnostic("결과는 확정됐으나 연결 정리를 마치지 못했습니다.", program: "FolioCLI") }
        try write(result.json)
        return result.exitCode
      } catch {
        try? await host.close()
        throw error
      }
    } catch {
      let local = error as? FolioAgentError
      let message = local?.localizedDescription ?? "명령을 완료하지 못했습니다. 입력 파일·접근 권한·연결 상태를 확인하세요."
      FolioAgentHostFactory.diagnostic(message, program: "FolioCLI")
      if let result = try? FolioCommandResponse.make(command: command,
        body: ["ok": false, "error": ["code": local?.code ?? "unavailable", "message": message]],
        namespace: "com.folio.cli", workspaceID: nil, isError: true) {
        try? write(result.json)
        return result.exitCode
      }
      return 4
    }
  }

  private static func write(_ json: String) throws {
    try FileHandle.standardOutput.write(contentsOf: Data((json + "\n").utf8))
  }

  private static func printSchema(_ catalog: [FolioKnowledgeToolDescriptor], single: Bool) throws {
    let rows: [[String: Any]] = try catalog.map { descriptor in
      ["name": descriptor.name, "description": descriptor.description,
        "readOnly": descriptor.readOnly, "destructive": descriptor.destructive,
        "inputSchema": try JSONSerialization.jsonObject(with: Data(descriptor.inputSchemaJSON.utf8)),
        "outputSchema": try JSONSerialization.jsonObject(with: Data(descriptor.outputSchemaJSON.utf8))]
    }
    // Catalogue discovery is larger than one bounded domain record. These are
    // trusted Core schemas; untrusted command input still uses the strict owner.
    let value: Any = single ? rows[0] : rows
    let bytes = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    try write(String(decoding: bytes, as: UTF8.self))
  }

  private static func printHelp(_ catalog: [FolioKnowledgeToolDescriptor], selected: FolioKnowledgeToolDescriptor?) {
    print("FolioCLI — 개인 자료함 명령")
    print("FolioCLI <명령> --workspace /절대/자료함 [--allow-writes] [--input FILE|-] [--file PATH] [--output PATH]")
    print("         [--icloud-container ID] [--state-directory /절대/상태/경로]")
    print("FolioCLI [명령] --schema | --help")
    if let selected { print("\n" + selected.name + "\n" + selected.description); return }
    for readOnly in [true, false] {
      print(readOnly ? "\n조회·내보내기:" : "\n변경 준비·실행:")
      for descriptor in catalog where descriptor.readOnly == readOnly {
        let summary = descriptor.description.components(separatedBy: ". ").first ?? descriptor.description
        print("  " + descriptor.name + " · " + summary)
      }
    }
    print("\n입력은 JSON입니다. --file은 선택한 파일 권한을 fileID로 전달하며 --output은 새 파일에만 복사합니다.")
  }
}
#endif

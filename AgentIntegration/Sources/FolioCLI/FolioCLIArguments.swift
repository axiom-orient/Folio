#if os(macOS)
import Foundation
import FolioAgentHost

struct FolioCLIArguments: Sendable {
  var host = FolioHostOptions()
  var command: String?
  var help = false
  var schema = false
  var input: String?
  var selectedFile: URL?
  var output: URL?

  static func parse(_ arguments: [String]) throws -> Self {
    var value = Self(), offset = 0
    while offset < arguments.count {
      if try value.host.consume(arguments, offset: &offset) { continue }
      let flag = arguments[offset]
      switch flag {
      case "--help", "-h": value.help = true; offset += 1
      case "--schema": value.schema = true; offset += 1
      case "--input", "--file", "--output":
        guard offset + 1 < arguments.count, !arguments[offset + 1].isEmpty,
          !arguments[offset + 1].hasPrefix("--"), !arguments[offset + 1].utf8.contains(0) else {
          throw FolioAgentError.usage("\(flag)에 사용할 파일을 지정하세요.")
        }
        let path = arguments[offset + 1]
        if flag == "--input" {
          guard value.input == nil else { throw FolioAgentError.usage("--input은 한 번만 지정하세요.") }
          value.input = path
        } else {
          guard path != "-" else { throw FolioAgentError.usage("\(flag)에는 실제 파일 경로가 필요합니다.") }
          let url = URL(fileURLWithPath: path).standardizedFileURL
          if flag == "--file" {
            guard value.selectedFile == nil else { throw FolioAgentError.usage("--file은 한 번만 지정하세요.") }
            value.selectedFile = url
          } else {
            guard value.output == nil else { throw FolioAgentError.usage("--output은 한 번만 지정하세요.") }
            value.output = url
          }
        }
        offset += 2
      default:
        guard !flag.hasPrefix("-"), value.command == nil else {
          throw FolioAgentError.usage("명령 하나와 지원하는 인수만 지정하세요. --help로 사용법을 확인하세요.")
        }
        value.command = flag; offset += 1
      }
    }
    guard !(value.help && value.schema) else { throw FolioAgentError.usage("--help와 --schema 중 하나만 지정하세요.") }
    if !value.help && !value.schema {
      guard value.command != nil else { throw FolioAgentError.usage("실행할 명령을 지정하세요. --help로 목록을 확인하세요.") }
      _ = try value.host.sourceRoot()
    }
    return value
  }
}
#endif

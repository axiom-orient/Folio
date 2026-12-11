import FolioKnowledge
import FolioKnowledgeApple
@testable import FolioUI
import Foundation
import Testing

@Test(.enabled(if: ProcessInfo.processInfo.environment["FOLIO_TEST_SYSTEM_MODEL"] == "1"))
func onDeviceKnowledgeSuggestionsReadAKoreanNote() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  let sourceRoot = folder.appendingPathComponent("Source")
  defer { try? FileManager.default.removeItem(at: folder) }
  try WikiWorkspace.create(at: sourceRoot, name: "On-device suggestions")
  let workspace = try WikiWorkspace(root: sourceRoot, localStateDirectory: folder.appendingPathComponent("State"))
  let original = "---\nid: korean\n---\n# 학습\n간격 반복은 반복 학습의 한 방식이다. 이 방법은 복습 시간을 나누어 배치한다.\n"
  try original.write(to: sourceRoot.appendingPathComponent("notes/korean.md"), atomically: true, encoding: .utf8)
  let sources = try await workspace.knowledgeSuggestionSources(documentID: "korean")
  let source = try #require(sources.first)
  let result = try await workspace.generateKnowledgeSuggestions(for: source, provider: FolioOnDeviceKnowledgeSuggestions())
  #expect(result.candidates.contains { $0.concept != nil })
  #expect(result.candidates.contains { $0.relation != nil })
  for candidate in result.candidates {
    #expect(try await workspace.readKnowledgeEvidence(candidate.evidence) == candidate.evidence.text)
  }
  #expect(try await workspace.knowledgeMapPage().connections.isEmpty)
}

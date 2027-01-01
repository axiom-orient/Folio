#if os(macOS)
import AppKit
import ApplicationServices
import SwiftUI
import Testing
import FolioOntology
import FolioKnowledge
import FolioKnowledgeApple
@testable import FolioUI

/// Never touches a user's documents or a live model. Opt in on a windowed Mac.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FOLIO_NATIVE_REVIEW"] == "1"))
struct NativeReviewTests {
  private static let launched: Void = {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    if !application.isRunning { application.finishLaunching() }
  }()

  private struct Candidate: WikiKnowledgeSuggestionProvider {
    let identifier = "review-test"
    func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
      guard let block = input.blocks.first(where: { $0.text.contains("실내 수영장") }) else {
        return .init(concepts: [], relations: [])
      }
      return .init(concepts: [.init(key: 1, name: "실내 수영장", kind: .concept, block: block.key,
        quote: "실내 수영장은 토요일에 오후 두 시부터 이용할 수 있습니다.")], relations: [])
    }
  }

  @Test func oneSelectedDocumentOpensInTheActualEditorWithoutSaving() async throws {
    _ = Self.launched
    let f = try await KnowledgeNoteFixture()
    defer { f.cleanup() }
    let window = WikiWindowState()
    let file = f.root.appending(path: "notes/pool.md")
    let original = Data("---\nid: pool\n---\n# 수영장 이용 안내\n\n실내 수영장은 토요일에 오후 두 시부터 이용할 수 있습니다.\n".utf8)
    try original.write(to: file)
    await f.model.refresh()
    await f.model.attach(window)
    window.selectedDocumentID = "pool"
    await f.model.loadSelection(window)
    let panel = reviewPanel(width: 680, height: 410)
    defer { panel.close() }
    do {
      let selected = try #require(f.model.editorSelection(in: window))
      let editor = NSHostingView(rootView: WikiDocumentView(model: f.model, window: window))
      let outcome = await f.model.openEditor(selected, in: window) {
        panel.contentView = editor
        panel.orderFrontRegardless()
        return panel.isVisible
      }
      try #require(outcome == .opened)
      let result = await f.model.openEditor(selected, in: window) { Issue.record("Duplicate presentation"); return false }
      #expect(result == .alreadyOpen)
      #expect(try Data(contentsOf: file) == original)
      #expect(f.model.drafts["pool"]?.isDirty == false)
      try await snapshot(editor, name: "editor")
      panel.orderOut(nil)
      await f.model.detach(window)
    } catch { await f.model.close(); throw error }
    await f.model.close()
  }

  @Test(arguments: ["defer", "reject", "approve", "changed"])
  func reviewedNativeAction(_ choice: String) async throws {
    _ = Self.launched
    let f = try await KnowledgeNoteFixture()
    defer { f.cleanup() }
    let panel = reviewPanel(width: 510, height: 398)
    defer { panel.close() }
    do {
      let file = f.root.appending(path: "notes/pool.md")
      let original = Data("---\nid: pool\n---\n# 수영장 이용 안내\n\n실내 수영장은 토요일에 오후 두 시부터 이용할 수 있습니다.\n".utf8)
      try original.write(to: file)
      await f.model.refresh()
      let workspace = try #require(f.model.workspace)
      let source = try #require(try await workspace.knowledgeSuggestionSources(documentID: "pool").first)
      let run = try await workspace.generateKnowledgeSuggestions(for: source, provider: Candidate())
      let item = try #require(run.candidates.first)
      var deliveries = 0, deferrals = 0
      let screen = FolioKnowledgeSuggestionReviewView(model: f.model, source: source, suggestion: item,
        candidates: run.candidates, onDefer: { deferrals += 1 }) { _ in
        deliveries += 1
      }
      let host = NSHostingView(rootView: screen)
      panel.contentView = host
      panel.orderFrontRegardless()
      try await snapshot(host, name: "review")
      #expect(try await workspace.knowledgeGraphInventory().concepts.isEmpty)
      if choice == "changed" {
        try Data("---\nid: pool\n---\n# 수영장\n휴관합니다.\n".utf8).write(to: file, options: .atomic)
      }
      let id = "suggestion-" + (choice == "changed" ? "approve" : choice)
      let pressed = Self.control(id, in: panel)?.accessibilityPerformPress?() == true
      print("REVIEW attempted", choice, pressed, deferrals)
      try #require(pressed)
      if ["approve", "reject"].contains(choice) {
        for _ in 0..<80 where deliveries == 0 { try await Task.sleep(for: .milliseconds(35)) }
        #expect(deliveries == 1)
      } else { try await Task.sleep(for: .milliseconds(350)); #expect(deliveries == 0) }
      print("REVIEW completed", choice, deliveries, deferrals)
      #expect(deferrals == (choice == "defer" ? 1 : 0))
      let stored = try await workspace.knowledgeGraphInventory()
      #expect(stored.concepts.count == (choice == "approve" ? 1 : 0))
      if choice != "changed" {
        let state = try await workspace.knowledgeSuggestionReview(for: source).candidates.first?.state
        #expect(state == (choice == "approve" ? .accepted : choice == "reject" ? .rejected : .reviewable))
        #expect(try Data(contentsOf: file) == original)
      } else {
        try await snapshot(host, name: "changed")
        #expect(Self.control("suggestion-approve", in: panel) == nil)
        #expect(Self.control("suggestion-back", in: panel) != nil)
      }
    } catch { await f.model.close(); throw error }
    await f.model.close()
  }

  private func reviewPanel(width: CGFloat, height: CGFloat) -> NSPanel {
    let panel = NSPanel(contentRect: CGRect(x: 32, y: 70, width: width, height: height),
      styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.appearance = NSAppearance(named: .aqua)
    return panel
  }

  private static func control(_ identifier: String, in panel: NSPanel) -> AnyObject? {
    // Enable the accessibility tree for this process before asking for native children.
    let app = AXUIElementCreateApplication(getpid())
    var roots: CFTypeRef?
    _ = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &roots)
    var nodes: [AnyObject] = [panel]
    for _ in 0..<100 {
      guard !nodes.isEmpty else { break }
      let view = nodes.removeFirst()
      if view.accessibilityIdentifier?() == identifier { return view }
      let children = view.accessibilityChildren?() ?? []
      nodes.append(contentsOf: children.map { $0 as AnyObject })
    }
    return nil
  }

  private func snapshot(_ host: NSView, name: String) async throws {
    try await Task.sleep(for: .milliseconds(380))
    host.layoutSubtreeIfNeeded()
    guard let directory = ProcessInfo.processInfo.environment["FOLIO_REVIEW_OUTPUT"] else { return }
    let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: image)
    let data = try #require(image.representation(using: .png, properties: [:]))
    try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"), options: .atomic)
  }
}
#endif

import Foundation
import FolioKnowledge
import FolioKnowledgeApple

/// A selection issued by one attached window. Callers cannot substitute another URL or revision.
public struct FolioEditorSelection: Equatable, Sendable {
  public let title: String
  public let documentID: String
  public let revision: String
  public let binding: String
  let path: String
  let windowID: UUID
  let navigation: Int
  let generation: Int
  let editing: Int
}

public enum FolioEditorOutcome: Sendable, Equatable {
  case opened, alreadyOpen, blocked, unconfirmed
}

extension WikiWindowState {
  func beginEditing() {
    editorStartsAtEnd = false
    isEditing = true
  }

  /// Only attached, visible and editable native controls count as an observation.
  func observeEditor(_ key: ObjectIdentifier, documentID: String, ready: @escaping @MainActor () -> Bool) {
    editorControls[key] = (documentID, ready)
  }

  func forgetEditor(_ key: ObjectIdentifier) { editorControls[key] = nil }

  func confirmsEditor(_ id: String) -> Bool {
    let visible = editorControls.values.filter { $0.ready() }
    return visible.count == 1 && visible.first?.id == id && selectedDocumentID == id && isEditing
  }
}

extension WikiAppModel {
  public func editorSelection(in window: WikiWindowState) -> FolioEditorSelection? {
    guard windows[window.id] === window, hasOpenWorkspace, canAcceptPrivateEdits, !isBusy,
      let doc = session.document(id: window.selectedDocumentID), let draft = drafts[doc.id],
      draft.path == doc.relativePath, draft.revision == doc.revision, !draft.isDirty,
      WikiAttachmentImport.unmodifiedPDFPath(in: doc) == nil,
      (try? WikiMarkdownParser.isDerivedKnowledgeNote(bytes: Data(draft.text.utf8))) == false,
      let workspaceID = snapshot?.workspace.id else { return nil }
    let components = [workspaceID.uuidString, window.id.uuidString, String(window.navigationGeneration),
      String(workspaceGeneration), String(editorGeneration), doc.id, doc.revision]
    guard let bytes = try? JSONEncoder().encode(components) else { return nil }
    return .init(title: doc.title, documentID: doc.id, revision: doc.revision, binding: SourceDigest.sha256(bytes),
      path: doc.relativePath, windowID: window.id, navigation: window.navigationGeneration,
      generation: workspaceGeneration, editing: editorGeneration)
  }

  /// The host presents its existing window. A route change alone never confirms an editor.
  public func openEditor(_ target: FolioEditorSelection, in window: WikiWindowState,
    present: @MainActor () -> Bool
  ) async -> FolioEditorOutcome {
    guard !Task.isCancelled, let workspace, editorSelection(in: window) == target else { return .blocked }
    do {
      let bytes = try await workspace.source(relativePath: target.path)
      guard SourceDigest.sha256(bytes) == target.revision,
        !Task.isCancelled, editorSelection(in: window) == target else { return .blocked }
    } catch { return .blocked }
    if window.confirmsEditor(target.documentID) { return .alreadyOpen }
    guard present() else { return .blocked }
    guard !Task.isCancelled, self.workspace === workspace, editorSelection(in: window) == target else {
      return .unconfirmed
    }
    window.destination = .library
    window.beginEditing()
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while ContinuousClock.now < deadline {
      guard !Task.isCancelled, hasOpenWorkspace, self.workspace === workspace, windows[window.id] === window,
        window.navigationGeneration == target.navigation, workspaceGeneration == target.generation,
        editorGeneration == target.editing, window.selectedDocumentID == target.documentID,
        window.isEditing else { return .unconfirmed }
      if window.confirmsEditor(target.documentID) {
        guard let bytes = try? await workspace.source(relativePath: target.path),
          SourceDigest.sha256(bytes) == target.revision, self.workspace === workspace,
          !Task.isCancelled, editorSelection(in: window) == target, window.confirmsEditor(target.documentID)
        else { return .unconfirmed }
        return .opened
      }
      do { try await Task.sleep(for: .milliseconds(40)) } catch { return .unconfirmed }
    }
    return .unconfirmed
  }
}

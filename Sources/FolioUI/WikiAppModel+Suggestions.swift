import FolioKnowledgeApple
import Foundation

extension WikiAppModel {
  /// Only generation depends on the provider. Existing proposals remain reviewable.
  var knowledgeSuggestionUnavailableReason: String? {
    guard let knowledgeSuggestionProvider else { return "자동 제안 기능이 연결되어 있지 않습니다." }
    do {
      try knowledgeSuggestionProvider.checkAvailability()
      return nil
    } catch { return error.localizedDescription }
  }

  var automaticKnowledgeSuggestions: Bool {
    get { knowledgeSuggestionSettingsKey.map { UserDefaults.standard.bool(forKey: $0) } ?? false }
    set {
      guard let key = knowledgeSuggestionSettingsKey else { return }
      UserDefaults.standard.set(newValue, forKey: key)
      if !newValue { cancelAutomaticKnowledgeSuggestions() }
      else { knowledgeSuggestionMessage = nil }
    }
  }

  private var knowledgeSuggestionSettingsKey: String? {
    snapshot.map { "Folio.automaticKnowledgeSuggestions." + $0.workspace.id.uuidString }
  }

  func enqueueKnowledgeSuggestions(documentID: String, attachment: String? = nil) {
    guard automaticKnowledgeSuggestions, hasOpenWorkspace, knowledgeSuggestionUnavailableReason == nil else { return }
    queuedKnowledgeSources[documentID] = .some(attachment)
    guard knowledgeSuggestionTask == nil else { return }
    let generation = workspaceGeneration
    knowledgeSuggestionTask = Task { [weak self] in
      await self?.prepareQueuedKnowledgeSuggestions(generation: generation)
    }
  }

  func cancelAutomaticKnowledgeSuggestions() {
    knowledgeSuggestionTask?.cancel()
    queuedKnowledgeSources.removeAll()
  }

  private func prepareQueuedKnowledgeSuggestions(generation: Int) async {
    defer {
      knowledgeSuggestionTask = nil
      if let next = queuedKnowledgeSources.first { enqueueKnowledgeSuggestions(documentID: next.key, attachment: next.value) }
    }
    while let next = queuedKnowledgeSources.sorted(by: { $0.key < $1.key }).first,
      let workspace, let knowledgeSuggestionProvider, workspaceGeneration == generation,
      automaticKnowledgeSuggestions, hasOpenWorkspace, !Task.isCancelled {
      queuedKnowledgeSources.removeValue(forKey: next.key)
      do {
        let sources = try await workspace.knowledgeSuggestionSources(documentID: next.key)
        for source in sources where next.value.map({ source.relativePath == $0 }) ?? true {
          try Task.checkCancellation()
          var review = try await workspace.knowledgeSuggestionReview(for: source)
          while !review.finished {
            try Task.checkCancellation()
            guard workspaceGeneration == generation, hasOpenWorkspace else { return }
            review = try await workspace.generateKnowledgeSuggestions(for: source, provider: knowledgeSuggestionProvider)
            knowledgeSuggestionRefreshID = UUID()
          }
        }
      } catch is CancellationError { return }
      catch {
        // Opening the document still offers manual generation and its full error.
        guard workspaceGeneration == generation, !Task.isCancelled else { return }
        knowledgeSuggestionMessage = "제안을 자동으로 준비하지 못했습니다. " + error.localizedDescription
      }
      knowledgeSuggestionRefreshID = UUID()
    }
  }
}

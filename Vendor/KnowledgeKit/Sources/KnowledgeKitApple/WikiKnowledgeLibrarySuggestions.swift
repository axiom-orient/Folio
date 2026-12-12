import Foundation
import FolioKnowledge

/// A lightweight index of the existing per-source reviews. Never contains the
/// text of an unreviewed claim or materializes all PDF candidates at once.
public struct WikiKnowledgeSuggestionOverview: Sendable {
  public struct Entry: Identifiable, Sendable {
    public let source: WikiKnowledgeSource
    public let pending: Int
    public let finished: Bool
    public let incomplete: Bool
    public var id: String { source.id }
  }

  public let entries: [Entry]
  public let diagnostics: [String]
  public var complete: Bool { diagnostics.isEmpty && entries.allSatisfy { $0.finished && !$0.incomplete } }
}

extension WikiWorkspace {
  public func knowledgeSuggestionOverview() async throws -> WikiKnowledgeSuggestionOverview {
    try await librarySuggestions(provider: nil)
  }

  /// Resumes unfinished sources only. Cancelling leaves the last completed batch
  /// in each source's review. No concept, assertion or profile is written here.
  public func analyzeKnowledgeLibrary(provider: any WikiKnowledgeSuggestionProvider) async throws -> WikiKnowledgeSuggestionOverview {
    try provider.checkAvailability()
    return try await librarySuggestions(provider: provider)
  }

  private func librarySuggestions(provider: (any WikiKnowledgeSuggestionProvider)?) async throws -> WikiKnowledgeSuggestionOverview {
    let inventory = try await knowledgeInventory()
    var entries: [WikiKnowledgeSuggestionOverview.Entry] = []
    var diagnostics = inventory.diagnostics
    for source in inventory.sources {
      try Task.checkCancellation()
      do {
        var review = suggestionReview(try suggestionRun(source).0, source: source)
        if let provider {
          do {
            while !review.finished {
              try Task.checkCancellation()
              review = try await generateKnowledgeSuggestions(for: source, provider: provider)
            }
          } catch is CancellationError { throw CancellationError() }
          catch {
            try requireKnowledgeAccess()
            diagnostics.append("\(source.title) · \(error.localizedDescription)")
            review = try knowledgeSuggestionReview(for: source)
          }
        }
        entries.append(.init(source: source, pending: review.candidates.count { $0.state == .reviewable },
          finished: review.finished, incomplete: review.incomplete))
      } catch is CancellationError { throw CancellationError() }
      catch {
        try requireKnowledgeAccess()
        diagnostics.append("\(source.title) · \(error.localizedDescription)")
      }
    }
    try Task.checkCancellation()
    try requireKnowledgeAccess()
    entries.sort { left, right in
      if (left.pending > 0) != (right.pending > 0) { return left.pending > 0 }
      return left.source.title == right.source.title ? left.id < right.id : left.source.title < right.source.title
    }
    return .init(entries: entries, diagnostics: diagnostics)
  }
}

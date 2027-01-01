import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import Observation
import SwiftUI

/// One inventory snapshot belongs to one query/review request. The view owns
/// the loading task; this state rejects late or cancelled completions.
@MainActor @Observable final class FolioKnowledgeAssertionList {
  struct Request: Hashable {
    let query: String
    let refreshID: UUID
    let includesHistory: Bool
  }
  private enum State {
    case loading, loaded(WikiKnowledgeAssertionInventory), failed(String)
  }
  var query = ""
  var includesHistory = false
  private var refreshID = UUID()
  private var state = State.loading
  var request: Request { .init(query: query.trimmingCharacters(in: .whitespacesAndNewlines), refreshID: refreshID, includesHistory: includesHistory) }
  var isLoading: Bool { if case .loading = state { true } else { false } }
  var records: [WikiKnowledgeAssertionRecord] {
    if case .loaded(let result) = state { result.records } else { [] }
  }
  var diagnostics: [String] {
    switch state { case .loaded(let result): result.diagnostics; case .failed(let reason): [reason]; case .loading: [] }
  }
  var statusTitle: String? {
    switch state {
    case .loaded(let result) where !result.complete:
      result.records.isEmpty ? "주장 목록을 모두 확인하지 못했습니다." : "일부 주장을 확인하지 못했습니다."
    case .failed: "주장 목록을 확인하지 못했습니다."
    default: nil
    }
  }
  var emptyTitle: String? {
    guard case .loaded(let result) = state, result.complete, result.records.isEmpty else { return nil }
    return request.query.isEmpty ? "저장한 주장이 없습니다" : "일치하는 주장이 없습니다"
  }
  func refresh() { refreshID = UUID() }
  func load(_ submitted: Request,
    read: @MainActor () async throws -> WikiKnowledgeAssertionInventory
  ) async {
    guard !Task.isCancelled, submitted == request else { return }
    state = .loading
    do {
      let result = try await read()
      guard !Task.isCancelled, submitted == request else { return }
      state = .loaded(result)
    } catch is CancellationError { }
    catch {
      guard !Task.isCancelled, submitted == request else { return }
      state = .failed(error.localizedDescription)
    }
  }
}

/// Structured records are read directly. Only source opening and explicit editing create another sheet.
struct FolioKnowledgeAssertionsView: View {
  let model: WikiAppModel
  let documentID: String?
  let conceptID: String?
  let onSaved: (() -> Void)?
  private let generation: Int
  @Environment(\.dismiss) private var dismiss
  @State private var listing = FolioKnowledgeAssertionList()
  @State private var message: String?
  @State private var knowledgeChanged = false
  @State private var sheet: Sheet?
  @State private var task: Task<Void, Never>?

  private enum Sheet: Identifiable {
    case source(FolioKnowledgeSourceSelection), edit(WikiKnowledgeAssertionReview)
    var id: String {
      switch self {
      case .source(let selection): selection.id.uuidString
      case .edit(let review): "edit:" + review.record.assertion.id
      }
    }
  }

  init(model: WikiAppModel, documentID: String? = nil, conceptID: String? = nil, onSaved: (() -> Void)? = nil) {
    self.model = model; self.documentID = documentID; self.conceptID = conceptID
    self.onSaved = onSaved
    generation = model.workspaceGeneration
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 20) {
          Toggle("이전 판단과 정정 충돌도 보기", isOn: $listing.includesHistory)
            .font(.callout).toggleStyle(.switch).accessibilityIdentifier("assertion-include-history")
          if listing.isLoading { ProgressView("주장 확인 중…") }
          if let message { Text(message).foregroundStyle(.secondary) }
          if let status = listing.statusTitle {
            DisclosureGroup(status) {
              ForEach(Array(listing.diagnostics.enumerated()), id: \.offset) { item in
                Text(item.element).font(.callout).textSelection(.enabled)
              }
            }.foregroundStyle(.secondary)
          }
          if let title = listing.emptyTitle {
            ContentUnavailableView(title, systemImage: listing.request.query.isEmpty ? "text.book.closed" : "magnifyingglass")
          }
          ForEach(listing.records, id: \.assertion.id) { record in
            FolioKnowledgeAssertionRow(assertion: record.assertion, onOpen: open, onEdit: { edit(record) })
              .accessibilityIdentifier("assertion-record-" + record.assertion.id)
          }
        }.frame(maxWidth: 660, alignment: .leading).padding(20).frame(maxWidth: .infinity)
      }
      .navigationTitle("저장한 주장")
      .searchable(text: $listing.query, prompt: "주장·조건에서 찾기")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
      .task(id: listing.request) { await load(listing.request) }
      .onChange(of: listing.request) { _, _ in task?.cancel(); message = nil }
      .onChange(of: model.workspaceGeneration) { _, _ in task?.cancel(); dismiss() }
      .onDisappear { task?.cancel() }
      .sheet(item: $sheet, onDismiss: {
        guard knowledgeChanged else { return }
        knowledgeChanged = false
        listing.refresh()
      }) { destination in
        switch destination {
        case .source(let selection):
          if isCurrent { FolioKnowledgeSourceView(selection: selection) }
          else { ContentUnavailableView("자료함을 다시 열어 주세요", systemImage: "doc.richtext") }
        case .edit(let review):
          if let focus = review.record.assertion.allEvidence.first, isCurrent {
            FolioKnowledgeAssertionView(model: model, focus: focus, existing: review.record, review: review,
              onSaved: { knowledgeChanged = true; onSaved?() })
          }
        }
      }
    }.folioSheetSize(width: 700, height: 650)
  }

  private var isCurrent: Bool { model.hasOpenWorkspace && model.workspaceGeneration == generation }
  private func edit(_ record: WikiKnowledgeAssertionRecord) {
    guard isCurrent, !listing.isLoading, let workspace = model.workspace else { return }
    let captured = listing.request
    task?.cancel()
    task = Task { @MainActor in
      do {
        let review = try await workspace.reviewKnowledgeAssertion(id: record.assertion.id)
        guard isCurrent, !Task.isCancelled, captured == listing.request else { return }
        sheet = .edit(review)
      } catch {
        if isCurrent && !Task.isCancelled && captured == listing.request { message = folioAssertionReviewMessage(error) }
      }
    }
  }
  private func open(_ evidence: WikiKnowledgeEvidence) {
    guard isCurrent, !listing.isLoading, let workspace = model.workspace else { return }
    let captured = listing.request
    task?.cancel()
    task = Task { @MainActor in
      do {
        let selection = try await FolioKnowledgeSourceSelection.load(evidence, in: workspace)
        guard isCurrent, !Task.isCancelled, captured == listing.request else { return }
        sheet = .source(selection)
      } catch {
        if isCurrent && !Task.isCancelled && captured == listing.request {
          if case WikiError.unavailable(let reason) = error { message = reason }
          else { message = "원문이나 연결한 개념이 바뀌었습니다. 다시 확인해 주세요." }
        }
      }
    }
  }
  private func load(_ submitted: FolioKnowledgeAssertionList.Request) async {
    guard isCurrent, let workspace = model.workspace else { return }
    await listing.load(submitted) {
      if !submitted.query.isEmpty { try await Task.sleep(for: .milliseconds(200)) }
      let result = try await workspace.knowledgeAssertionInventory(conceptID: conceptID, documentID: documentID,
        query: submitted.query.isEmpty ? nil : submitted.query, limit: 100, currentOnly: !submitted.includesHistory)
      guard isCurrent else { throw CancellationError() }
      return result
    }
  }
}

func folioAssertionReviewMessage(_ error: any Error) -> String {
  if case WikiError.invalidSource(let reason) = error { return reason }
  return "주장이나 원문을 확인할 수 없습니다. 원문이 바뀌었다면 근거를 다시 찾은 뒤 저장해 주세요."
}

import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import SwiftUI

/// Structured records are read directly. Only source opening and explicit editing create another sheet.
struct FolioKnowledgeAssertionsView: View {
  let model: WikiAppModel
  let documentID: String?
  let conceptID: String?
  let onSaved: (() -> Void)?
  private let generation: Int
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""
  @State private var records: [WikiKnowledgeAssertionRecord] = []
  @State private var complete = true
  @State private var message: String?
  @State private var loading = false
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
          if loading { ProgressView("주장 확인 중…") }
          if let message { Text(message).foregroundStyle(.secondary) }
          if !complete { Text("일부 주장만 확인했습니다. 검색어를 좁히거나 원문을 다시 확인해 주세요.").foregroundStyle(.secondary) }
          if !loading && records.isEmpty {
            ContentUnavailableView("저장한 주장이 없습니다", systemImage: "text.book.closed")
          }
          ForEach(records, id: \.assertion.id) { record in
            FolioKnowledgeAssertionRow(assertion: record.assertion, onOpen: open, onEdit: { edit(record) })
          }
        }.frame(maxWidth: 660, alignment: .leading).padding(20).frame(maxWidth: .infinity)
      }
      .navigationTitle("저장한 주장")
      .searchable(text: $query, prompt: "주장·조건에서 찾기")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
      .task(id: query) { await load() }
      .onChange(of: model.workspaceGeneration) { _, _ in task?.cancel(); dismiss() }
      .onDisappear { task?.cancel() }
      .sheet(item: $sheet, onDismiss: { Task { await load() } }) { destination in
        switch destination {
        case .source(let selection):
          if isCurrent { FolioKnowledgeSourceView(selection: selection) }
          else { ContentUnavailableView("자료함을 다시 열어 주세요", systemImage: "doc.richtext") }
        case .edit(let review):
          if let focus = review.record.assertion.allEvidence.first, isCurrent {
            FolioKnowledgeAssertionView(model: model, focus: focus, existing: review.record, review: review, onSaved: onSaved)
          }
        }
      }
    }.folioSheetSize(width: 700, height: 650)
  }

  private var isCurrent: Bool { model.hasOpenWorkspace && model.workspaceGeneration == generation }
  private func edit(_ record: WikiKnowledgeAssertionRecord) {
    guard isCurrent, let workspace = model.workspace else { return }
    task?.cancel()
    task = Task { @MainActor in
      do {
        let review = try await workspace.reviewKnowledgeAssertion(id: record.assertion.id)
        guard isCurrent, !Task.isCancelled else { return }
        sheet = .edit(review)
      } catch {
        if isCurrent && !Task.isCancelled { message = folioAssertionReviewMessage(error) }
      }
    }
  }
  private func open(_ evidence: WikiKnowledgeEvidence) {
    guard isCurrent, let workspace = model.workspace else { return }
    task?.cancel()
    task = Task { @MainActor in
      do {
        let selection = try await FolioKnowledgeSourceSelection.load(evidence, in: workspace)
        guard isCurrent, !Task.isCancelled else { return }
        sheet = .source(selection)
      } catch {
        if isCurrent && !Task.isCancelled {
          if case WikiError.unavailable(let reason) = error { message = reason }
          else { message = "원문이나 연결한 개념이 바뀌었습니다. 다시 확인해 주세요." }
        }
      }
    }
  }
  private func load() async {
    guard isCurrent, let workspace = model.workspace else { return }
    let submitted = query
    loading = true
    do {
      if !submitted.isEmpty { try await Task.sleep(for: .milliseconds(200)) }
      let result = try await workspace.knowledgeAssertionInventory(conceptID: conceptID, documentID: documentID,
        query: submitted.isEmpty ? nil : submitted, limit: 100)
      guard isCurrent, !Task.isCancelled, query == submitted else { return }
      records = result.records; complete = result.complete
      message = result.diagnostics.isEmpty ? nil : result.diagnostics.joined(separator: "\n")
      loading = false
    } catch is CancellationError { }
    catch {
      guard isCurrent, query == submitted else { return }
      records = []; complete = false; message = error.localizedDescription; loading = false
    }
  }
}

func folioAssertionReviewMessage(_ error: any Error) -> String {
  if case WikiError.invalidSource(let reason) = error { return reason }
  return "주장이나 원문을 확인할 수 없습니다. 원문이 바뀌었다면 근거를 다시 찾은 뒤 저장해 주세요."
}

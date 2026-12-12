import FolioKnowledgeApple
import SwiftUI

/// Existing and newly imported originals share the same review and checkpoint.
struct FolioLibrarySuggestionsView: View {
  let model: WikiAppModel
  let window: WikiWindowState
  @Environment(\.dismiss) private var dismiss
  @State private var overview: WikiKnowledgeSuggestionOverview?
  @State private var selected: WikiKnowledgeSource?
  @State private var analyzing = false
  @State private var message: String?
  @State private var refresh = UUID()

  var body: some View {
    NavigationStack {
      List {
        if analyzing {
          ProgressView("원문에서 지식 제안을 찾는 중…")
          Button("중단") { analyzing = false }
        } else if let overview {
          if overview.entries.contains(where: { !$0.finished }) {
            if let reason = model.knowledgeSuggestionUnavailableReason {
              Text(reason).foregroundStyle(.secondary)
            } else {
              Section {
                Button("미완료 자료 분석", systemImage: "sparkles") { analyzing = true }
              } footer: {
                Text("이 기기에서 제안을 준비합니다. 직접 채택한 기록만 지식에 추가됩니다.")
              }
            }
          } else if overview.entries.isEmpty && overview.diagnostics.isEmpty {
            Text("분석할 원본 노트나 PDF가 없습니다.")
          }
        } else if message == nil { ProgressView("자료 확인 중…") }
        if let message {
          Text(message)
          Button("다시 불러오기") { refresh = UUID() }
        }
        if let overview {
          if !overview.diagnostics.isEmpty {
            DisclosureGroup("일부 자료를 확인하지 못했습니다") {
              ForEach(Array(overview.diagnostics.enumerated()), id: \.offset) { Text($0.element).font(.caption) }
            }
          }
          ForEach(overview.entries) { entry in
            Button { selected = entry.source } label: {
              VStack(alignment: .leading, spacing: 4) {
                Text(entry.source.title)
                Text(entry.source.relativePath).lineLimit(1).truncationMode(.middle)
                  .font(.caption).foregroundStyle(.secondary)
                Text(status(entry)).font(.callout).foregroundStyle(.secondary)
              }
            }.disabled(analyzing)
          }
        }
      }
      .navigationTitle("자료함 지식 제안")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
      .sheet(item: $selected, onDismiss: { refresh = UUID() }) { source in
        FolioKnowledgeSuggestionsView(model: model, window: window, documentID: source.documentID,
          revision: source.documentRevision, initialSourceID: source.id)
      }
    }
    .task(id: refresh) { await load(analyze: false) }
    .task(id: analyzing) { if analyzing { await load(analyze: true) } }
    .onChange(of: model.workspaceGeneration) { _, _ in dismiss() }
    .onChange(of: model.hasOpenWorkspace) { _, open in if !open { dismiss() } }
    .folioSheetSize(width: 600, height: 640)
  }

  private func status(_ entry: WikiKnowledgeSuggestionOverview.Entry) -> String {
    let progress = entry.finished ? (entry.incomplete ? "일부 분석" : "분석 완료") : "미완료"
    return entry.pending == 0 ? progress : "검토할 제안 \(entry.pending)개 · " + progress
  }

  private func load(analyze: Bool) async {
    guard let workspace = model.workspace else { return }
    message = nil
    defer { if analyze { analyzing = false } }
    do {
      let result: WikiKnowledgeSuggestionOverview
      if analyze, let provider = model.knowledgeSuggestionProvider {
        result = try await workspace.analyzeKnowledgeLibrary(provider: provider)
        model.knowledgeSuggestionRefreshID = UUID()
      } else {
        result = try await workspace.knowledgeSuggestionOverview()
      }
      guard !Task.isCancelled, workspace === model.workspace else { return }
      overview = result
    } catch is CancellationError {
      if analyze { refresh = UUID() }
    } catch {
      guard !Task.isCancelled, workspace === model.workspace else { return }
      message = error.localizedDescription
    }
  }
}

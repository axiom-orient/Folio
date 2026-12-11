import FolioKnowledgeApple
import SwiftUI

struct FolioKnowledgePDFTablesView: View {
  let model: WikiAppModel
  let source: WikiKnowledgeSource
  let onSaved: () -> Void

  private enum Destination: Identifiable {
    case source(WikiKnowledgePDFPreview)
    case assertion([WikiKnowledgeEvidence])

    var id: String {
      switch self {
      case .source(let page): "pdf:\(page.pageIndex)"
      case .assertion(let evidence): "assertion:" + (evidence.first?.id ?? "")
      }
    }
  }

  @Environment(\.dismiss) private var dismiss
  @State private var page = 1
  @State private var pageCount = 0
  @State private var result: WikiKnowledgePDFTablePage?
  @State private var message: String?
  @State private var work: Task<Void, Never>?
  @State private var destination: Destination?

  var body: some View {
    NavigationStack {
      List {
        if pageCount > 0 {
          Section {
            Stepper("PDF \(page)쪽 / \(pageCount)쪽", value: $page, in: 1...pageCount)
              .disabled(work != nil)
              .accessibilityIdentifier("knowledge-table-page")
            Button("이 페이지에서 표 찾기", systemImage: "tablecells", action: inspect)
              .disabled(work != nil)
              .accessibilityIdentifier("knowledge-table-inspect")
            if work != nil {
              ProgressView("표의 셀과 원문 위치를 확인하는 중")
              Button("중단") { work?.cancel() }
            }
          }
        }
        if let message { Text(message).foregroundStyle(.secondary) }
        if let result {
          if result.incomplete {
            Text("일부 영역의 표 또는 글자를 확인하지 못했습니다.").foregroundStyle(.secondary)
          }
          if result.tables.isEmpty {
            Text("이 페이지에서 검토할 선 있는 표를 찾지 못했습니다.").foregroundStyle(.secondary)
          }
          ForEach(result.tables) { table in
            ForEach(table.rows) { row in
              tableRow(row, tableNumber: table.id + 1)
            }
          }
        }
      }
      .navigationTitle("표 근거 검토")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
      .onChange(of: page) { _, _ in result = nil; message = nil }
      .onChange(of: model.workspaceGeneration) { _, _ in dismiss() }
      .onDisappear { work?.cancel() }
      .task { await loadPageCount() }
      .sheet(item: $destination) { item in
        switch item {
        case .source(let preview):
          FolioKnowledgePDFView(preview: preview, title: source.title)
        case .assertion(let evidence):
          if let first = evidence.first {
            FolioKnowledgeAssertionView(model: model, focus: first, candidates: Array(evidence.dropFirst()),
              useAllInitialEvidence: true, onSaved: onSaved)
          }
        }
      }
    }.folioSheetSize(width: 680, height: 680)
  }

  private func tableRow(_ row: WikiKnowledgePDFTablePage.Row, tableNumber: Int) -> some View {
    Section("표 \(tableNumber) · \(row.id + 1)행") {
      ForEach(row.cells) { cell in
        Button { open(cell) } label: {
          VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: cell.evidence?.text ?? cell.text.split(whereSeparator: \.isNewline).joined(separator: " "))
            Text("\(cell.columns.lowerBound + 1)열 · " + (cell.evidence != nil ? "두 판독 일치" : "원문 확인 필요"))
              .font(.caption).foregroundStyle(.secondary)
          }
        }.accessibilityHint("PDF에서 셀의 위치를 엽니다.")
      }
      let evidence = row.cells.filter { $0.rows.lowerBound == $0.rows.upperBound }.compactMap(\.evidence)
      if !evidence.isEmpty {
        Button("이 행의 근거로 주장 작성", systemImage: "text.quote") { destination = .assertion(evidence) }
      }
    }
  }

  private func loadPageCount() async {
    guard let workspace = model.workspace else { return }
    do {
      let count = try await workspace.knowledgePDFPageCount(for: source)
      guard model.workspace === workspace, !Task.isCancelled else { return }
      pageCount = count
    } catch is CancellationError {}
    catch { if !Task.isCancelled { message = error.localizedDescription } }
  }

  private func inspect() {
    guard let workspace = model.workspace, work == nil else { return }
    let requestedPage = page
    result = nil
    message = nil
    work = Task {
      defer { work = nil }
      do {
        let review = try await workspace.inspectKnowledgePDFTables(for: source, pageIndex: requestedPage - 1)
        guard !Task.isCancelled, model.workspace === workspace, page == requestedPage else { return }
        result = review
      } catch is CancellationError {}
      catch {
        if !Task.isCancelled, model.workspace === workspace { message = error.localizedDescription }
      }
    }
  }

  private func open(_ cell: WikiKnowledgePDFTablePage.Cell) {
    guard let workspace = model.workspace, work == nil else { return }
    let requestedPage = page
    message = nil
    work = Task {
      defer { work = nil }
      do {
        let preview: WikiKnowledgePDFPreview
        if let evidence = cell.evidence { preview = try await workspace.previewKnowledgePDF(evidence) }
        else {
          preview = try await workspace.previewKnowledgeTableArea(for: source, pageIndex: requestedPage - 1,
            bounds: [cell.bounds])
        }
        guard !Task.isCancelled, model.workspace === workspace, page == requestedPage else { return }
        destination = .source(preview)
      } catch is CancellationError {}
      catch {
        if !Task.isCancelled, model.workspace === workspace { message = error.localizedDescription }
      }
    }
  }
}

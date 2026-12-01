import SwiftUI
import PDFKit
import FolioKnowledge
import FolioKnowledgeApple

/// The existing quotation stays visible; explicit approval creates a separate record.
struct FolioOCRCitationMigrationView: View {
  let model: WikiAppModel
  let origin: WikiOCRCitationOrigin
  @Environment(\.dismiss) private var dismiss
  private enum Phase {
    case stored
    case review(WikiOCRCitationMigrationReview)
    case saved(WikiOCRCitationMigrationRecord, WikiOCRCitationMigrationOperationStatus)
    case pending(WikiOCRCitationMigrationOperationStatus)
  }
  @State private var phase: Phase = .stored
  @State private var selected = Set<String>()
  @State private var showOldPosition = true
  @State private var newPreview: WikiKnowledgePDFPreview?
  @State private var working = false
  @State private var error: String?
  @State private var beganAutomaticComparison = false

  private var review: WikiOCRCitationMigrationReview? {
    if case .review(let value) = phase { value } else { nil }
  }
  private var saved: WikiOCRCitationMigrationRecord? {
    if case .saved(let value, _) = phase { value } else { nil }
  }
  private var outcome: WikiOCRCitationMigrationOperationStatus? {
    switch phase { case .saved(_, let value), .pending(let value): value; default: nil }
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        if newPreview != nil || review != nil {
          Picker("표시할 위치", selection: $showOldPosition) {
            Text("기존 위치").tag(true)
            Text("새 인용 위치").tag(false)
          }
          .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
        }
        MigrationPDF(preview: displayedPreview)
          .id(previewIdentity)
          .frame(minHeight: 220, maxHeight: .infinity)
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
              Text("이전에 저장한 문구").font(.caption).foregroundStyle(.secondary)
              Text(origin.evidence.text).textSelection(.enabled)
              if newPreview == nil {
                Text("저장 당시 문구와 위치 · 현재 OCR 결과가 아닙니다.")
                  .font(.caption).foregroundStyle(.secondary)
              }
            }
            if let saved {
              Text("승인한 새 인용").font(.caption).foregroundStyle(.secondary)
              ForEach(saved.migration.replacements) { item in Text(item.text).textSelection(.enabled) }
              Text(newPreview == nil ? "이관 기록은 보존되어 있습니다. 새 인용의 현재 위치는 확인하지 못했습니다."
                : (outcome?.operation.state == .committed ? "이관했습니다. 기존 인용과 기록은 그대로 보존했습니다."
                  : "새 인용이 보존되어 있습니다. 저장 완료 여부는 계속 확인할 수 있습니다."))
                .font(.caption).foregroundStyle(.secondary)
            } else if let review {
              Text("원문과 위치를 대조한 새 문구를 선택하세요.").font(.caption).foregroundStyle(.secondary)
              ForEach(review.candidates) { item in
                Button { toggle(item.id) } label: {
                  HStack(alignment: .top, spacing: 10) {
                    Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    Text(item.text).frame(maxWidth: .infinity, alignment: .leading)
                  }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("새 인용: " + item.text)
                .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
              }
            } else if let outcome {
              Text(outcome.operation.state == .committed
                ? "이전 저장은 완료됐지만 이관 기록의 현재 상태를 확인해야 합니다."
                : "이전 저장 결과가 불확실합니다. 다시 저장하지 않고 결과만 확인합니다.")
                .foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red).accessibilityIdentifier("ocr-migration-error") }
          }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }.frame(maxHeight: 260)
        action.padding(.horizontal).padding(.bottom, 12)
      }
      .navigationTitle(saved == nil ? "기존 인용 대조" : (newPreview == nil ? "이관 기록" : "이관한 인용"))
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() }.disabled(working) } }
      .interactiveDismissDisabled(working)
      .task { await observe(prepareIfReady: true) }
    }.folioSheetSize(width: 900, height: 820)
  }

  private var displayedPreview: WikiKnowledgePDFPreview {
    if !showOldPosition {
      if let newPreview { return newPreview }
      if let review, !selected.isEmpty, let preview = try? review.comparisonPreview(replacementIDs: selected.sorted()) { return preview }
    }
    return origin.preview
  }

  private var previewIdentity: String {
    (showOldPosition ? "old" : "new") + selected.sorted().joined() + (saved?.revision ?? "")
  }

  @ViewBuilder private var action: some View {
    if working {
      ProgressView("원문과 저장 상태 확인 중…").frame(maxWidth: .infinity)
    } else if saved != nil {
      if outcome?.operation.state != .committed {
        Button("저장 결과 확인") { Task { await observe() } }.buttonStyle(.borderedProminent)
      }
    } else if outcome != nil {
      Button("저장 결과 확인") { Task { await observe() } }.buttonStyle(.borderedProminent)
    } else if review != nil {
      Button("확인한 새 인용 저장") { Task { await approve() } }
        .buttonStyle(.borderedProminent).disabled(selected.isEmpty || selected.count > 8)
        .accessibilityIdentifier("approve-ocr-migration")
    } else {
      Button("새 OCR로 대조") { Task { await compare() } }
        .buttonStyle(.borderedProminent).accessibilityIdentifier("compare-ocr-migration")
    }
  }

  private func toggle(_ id: String) {
    if !selected.insert(id).inserted { selected.remove(id) }
    showOldPosition = selected.isEmpty
  }

  private func compare() async {
    guard !working, let workspace = model.workspace else { return }
    let generation = model.workspaceGeneration
    working = true; error = nil
    defer { working = false }
    do {
      try await prepareComparison(in: workspace, generation: generation)
    } catch is CancellationError { }
    catch {
      if model.hasOpenWorkspace, generation == model.workspaceGeneration { self.error = error.localizedDescription }
    }
  }

  private func prepareComparison(in workspace: WikiWorkspace, generation: Int) async throws {
    let value = try await workspace.reviewOCRCitationMigration(origin)
    try Task.checkCancellation()
    guard model.hasOpenWorkspace, generation == model.workspaceGeneration else { throw CancellationError() }
    phase = .review(value)
    selected = value.candidates.count == 1 ? Set(value.candidates.map(\.id)) : []
    showOldPosition = selected.isEmpty
  }

  private func approve() async {
    guard !working, let review else { return }
    working = true; error = nil
    let success = await model.saveOCRCitationMigration(review, replacementIDs: selected.sorted())
    if !success { error = model.message ?? "이관하지 못했습니다. 기존 인용은 보존했습니다." }
    working = false
    // Observe only; a failed/uncertain submission must never cause another write.
    await observe()
  }

  private func observe(prepareIfReady: Bool = false) async {
    guard !working, let workspace = model.workspace else { return }
    let generation = model.workspaceGeneration
    working = true
    defer { working = false }
    do {
      let state = try await workspace.ocrCitationMigrationState(origin)
      try Task.checkCancellation()
      guard model.hasOpenWorkspace, generation == model.workspaceGeneration else { return }
      switch state {
      case .ready:
        newPreview = nil
        if review == nil {
          phase = .stored
          if prepareIfReady, !beganAutomaticComparison {
            beganAutomaticComparison = true
            try await prepareComparison(in: workspace, generation: generation)
          }
        }
      case .pending(let status):
        phase = .pending(status); newPreview = nil; showOldPosition = true
      case .saved(let record, let status):
        // Keep the comparison visible until the new original has actually been
        // rechecked. A historical receipt alone must not label old bounds new.
        do {
          let preview = try await workspace.previewOCRCitationMigration(record)
          try Task.checkCancellation()
          guard model.hasOpenWorkspace, generation == model.workspaceGeneration else { return }
          newPreview = preview; showOldPosition = false
          phase = .saved(record, status)
        } catch is CancellationError { throw CancellationError() }
        catch {
          guard model.hasOpenWorkspace, generation == model.workspaceGeneration else { return }
          newPreview = nil; showOldPosition = true
          phase = .saved(record, status)
          self.error = "새 인용의 현재 원문 위치를 확인하지 못했습니다. " + error.localizedDescription
        }
      }
    } catch is CancellationError { }
    catch {
      if model.hasOpenWorkspace, generation == model.workspaceGeneration { self.error = error.localizedDescription }
    }
  }
}

private struct MigrationPDF: View {
  let preview: WikiKnowledgePDFPreview
  @State private var document: PDFDocument?
  var body: some View {
    Group {
      if let document, let page = document.page(at: preview.pageIndex) {
        FolioKnowledgePDFCanvas(document: document, page: page, bounds: preview.bounds)
      } else { ProgressView("원문 여는 중…") }
    }
    .task { document = FolioKnowledgePDFCanvas.snapshot(preview) }
    .accessibilityLabel("대조할 원문 \(preview.pageIndex + 1)쪽")
  }
}

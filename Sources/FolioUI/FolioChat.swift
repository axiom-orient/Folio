import FolioKnowledge
import FolioKnowledgeApple
import Foundation

#if os(iOS)
import SwiftUI

/// Search stays local. Only an explicit submit can consume the exact previewed passage.
@MainActor @Observable public final class FolioChat {
  private let model: WikiAppModel
  private let reader: any FolioReadingService
  private struct Query: Equatable {
    let text: String
    let generation: Int
    let pinnedID: String?
  }
  private struct Turn: Identifiable {
    let id = UUID()
    let question: String
    let attachmentSummary: String
    let answer: String
    let quote: String
    let evidence: WikiKnowledgeEvidence
  }
  private var matches: [WikiKnowledgeEvidence] = []
  private var pinned: WikiKnowledgeEvidence?
  private var selected = 0
  private var searched: Query?
  private var turns: [Turn] = []
  private var pending: String?
  private var failure: String?
  private var notice: String?
  private var sending: Task<Void, Never>?
  private var source: FolioKnowledgeSourceSelection?
  private var epoch: Int
  public var draft = "" { didSet { if !busy { failure = nil } } }
  public var busy: Bool { sending != nil }
  public var revision: Int { turns.count * 2 + (busy ? 1 : 0) }
  public var hasTurns: Bool { (!turns.isEmpty || busy) && epoch == generation }
  public var generation: Int { model.workspaceGeneration }
  public var canSend: Bool { epoch == generation && !busy && passage != nil && model.hasOpenWorkspace }
  private var query: Query { Query(text: draft.trimmingCharacters(in: .whitespacesAndNewlines), generation: generation, pinnedID: pinned?.id) }
  private var passage: WikiKnowledgeEvidence? {
    if let pinned, epoch == generation { return pinned }
    guard searched == query, matches.indices.contains(selected) else { return nil }
    return matches[selected]
  }

  public init(model: WikiAppModel, reader: any FolioReadingService) {
    self.model = model
    self.reader = reader
    epoch = model.workspaceGeneration
  }

  public func synchronizeWorkspace() {
    if epoch != generation { clear() }
  }

  public func clear() {
    stop(); failure = nil; pinned = nil
    epoch = generation
    draft = ""; matches = []; searched = nil; turns = []; source = nil; notice = nil
  }

  public func stop() { sending?.cancel() }

  private func search(_ captured: Query) async {
    guard !busy else { return }
    matches = []; selected = 0; searched = nil; notice = nil
    guard pinned == nil, !captured.text.isEmpty, model.hasOpenWorkspace, let service = model.session.service else { return }
    do {
      try await Task.sleep(for: .milliseconds(280))
      let answer = try await service.knowledgeAnswer(captured.text)
      try Task.checkCancellation()
      guard pinned == nil, query == captured, !busy else { return }
      if answer.concepts?.isAmbiguous == true {
        notice = "같은 이름의 개념이 있습니다. 질문을 더 구체적으로 적어 주세요."
      } else {
        matches = answer.evidence
        if matches.isEmpty { notice = "관련 원문이 없습니다. 책을 끄면 자료 없이 대화합니다." }
      }
      searched = captured
    } catch {
      if !Task.isCancelled, captured == query { notice = "자료를 찾지 못했습니다. 질문을 수정해 주세요." }
    }
  }

  public var originalPicker: some View {
    FolioKnowledgeQueryView(model: model, initialQuestion: draft, onSelectEvidence: { [weak self] evidence in
      guard let self, !self.busy, self.epoch == self.generation else { return }
      self.pinned = evidence
      self.matches = []; self.notice = nil; self.failure = nil
    })
  }

  public func submit(_ question: String, attachments: [FolioReadingInput] = []) {
    guard canSend, query.text == question, let evidence = passage, let workspace = model.workspace else { return }
    let generation = generation, model = model
    failure = nil; notice = nil; pending = question; draft = ""; searched = nil; matches = []
    sending = Task { @MainActor in
      defer { pending = nil; sending = nil }
      do {
        let response = try await reader.read(question: question, evidence: [evidence], in: workspace, modelID: nil, attachments: attachments) {
          try Task.checkCancellation()
          guard await MainActor.run(body: { model.hasOpenWorkspace && model.workspaceGeneration == generation })
          else { throw WikiError.changedSource }
        }
        try Task.checkCancellation()
        guard model.workspaceGeneration == generation, model.hasOpenWorkspace, response.citations.count == 1,
          let citation = response.citations.first, citation.index == 0 else { throw WikiError.changedSource }
        pinned = nil
        // Keep a receipt for comparison inputs without retaining image data in the transcript.
        let photos = attachments.filter { if case .jpeg = $0 { true } else { false } }.count
        let texts = attachments.count - photos
        let summary = [photos > 0 ? "사진 \(photos)장" : nil, texts > 0 ? "글 \(texts)건" : nil]
          .compactMap { $0 }.joined(separator: " · ")
        turns.append(Turn(question: question, attachmentSummary: summary, answer: response.statement, quote: citation.quote, evidence: evidence))
      } catch {
        guard generation == model.workspaceGeneration, model.hasOpenWorkspace else { return }
        draft = question
        if !Task.isCancelled {
          failure = error is WikiError ? "원문이 변경되었습니다. 다시 확인해 주세요." :
            (error as? any LocalizedError)?.errorDescription ?? "답변을 받지 못했습니다. 설정에서 모델을 확인하세요."
        }
      }
    }
  }

  private func open(_ item: WikiKnowledgeEvidence) {
    let captured = generation
    guard let workspace = model.workspace, epoch == captured else { return }
    Task {
      do {
        let selection = try await FolioKnowledgeSourceSelection.load(item, in: workspace)
        if captured == generation { source = selection }
      } catch { if captured == generation { notice = "원문이 변경되었거나 열 수 없습니다." } }
    }
  }

  public var preview: some View {
    let captured = query
    return VStack(alignment: .leading, spacing: 4) {
      if let item = passage {
        HStack(spacing: 8) {
          Button { self.open(item) } label: {
            HStack(spacing: 10) {
              Image(systemName: "text.quote")
              Text(verbatim: excerpt(item)).lineLimit(2).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.contentShape(Rectangle()).frame(minHeight: 44)
          }.buttonStyle(.plain).accessibilityLabel(excerpt(item)).accessibilityIdentifier("runo.evidence")
          if pinned != nil {
            Button {
              self.pinned = nil
              self.notice = nil
            } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
            .accessibilityLabel("원문 선택 해제")
          } else if matches.count > 1 {
            Menu {
              ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                Button { self.selected = index } label: {
                  Label(match.source.title + " · " + match.displayLocation,
                    systemImage: self.selected == index ? "checkmark" : "doc")
                }
              }
            } label: { Image(systemName: "chevron.up.chevron.down").frame(width: 44, height: 44) }
            .accessibilityLabel("원문 변경")
          }
        }
      } else if !captured.text.isEmpty, notice == nil, !busy {
        ProgressView().controlSize(.small)
      }
      if let notice = failure ?? notice { Text(notice).accessibilityIdentifier("runo.readingNotice") }
    }
    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 10)
    .task(id: captured) { await self.search(captured) }
    .sheet(item: Binding(get: { self.source }, set: { self.source = $0 })) { FolioKnowledgeSourceView(selection: $0) }
  }

  private func excerpt(_ item: WikiKnowledgeEvidence) -> String {
    let lines = item.text.split(separator: "\n", omittingEmptySubsequences: true)
    let body = lines.drop(while: { $0.hasPrefix("#") }).joined(separator: " ")
    return body.isEmpty ? item.text : body
  }

  public var transcript: some View {
    VStack(alignment: .leading, spacing: 22) {
      ForEach(turns) { turn in
        self.bubble(turn.question, summary: turn.attachmentSummary)
        Text(verbatim: turn.answer).lineSpacing(5).textSelection(.enabled)
          .accessibilityIdentifier("knowledge-answer")
        Button { self.open(turn.evidence) } label: {
          HStack(alignment: .top, spacing: 10) {
            Image(systemName: "text.quote")
            Text(verbatim: turn.quote).multilineTextAlignment(.leading).accessibilityIdentifier("knowledge-answer-quote")
            Spacer()
            Image(systemName: "arrow.up.right")
          }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel("원문 열기").accessibilityValue(turn.quote).accessibilityIdentifier("knowledge-answer-source")
      }
      if let pending { bubble(pending); ProgressView() }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func bubble(_ text: String, summary: String = "") -> some View {
    HStack {
      Spacer(minLength: 40)
      VStack(alignment: .trailing, spacing: 4) {
        if !summary.isEmpty {
          Label(summary, systemImage: "paperclip").font(.caption).foregroundStyle(.secondary)
        }
        Text(verbatim: text).textSelection(.enabled)
      }.padding(16)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
        .accessibilityIdentifier("runo.userMessage")
    }
  }
}
#endif

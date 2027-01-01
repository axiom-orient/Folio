import FolioKnowledge
import FolioKnowledgeApple
import Foundation
import PDFKit
import SwiftUI

/// One sheet owns the request, its admitted evidence, and the lifetime of its PDF snapshots.
public struct FolioKnowledgeQueryView: View {
  let model: WikiAppModel
  let window: WikiWindowState?
  let documentID: String?
  let selectionSource: WikiKnowledgeSource?
  let onSelectEvidence: ((WikiKnowledgeEvidence) -> Void)?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.folioPalette) private var palette
  @FocusState private var questionFocused: Bool
  @State private var question: String
  @State private var searchMode = SearchMode.keyword
  @State private var phase = Phase.ready
  @State private var result: QueryResult?
  @State private var message: String?
  @State private var detail: String?
  @State private var writing = false
  @State private var session: Session?
  @State private var task: Task<Void, Never>?
  @State private var operation = UUID()
  @State private var sheet: Sheet?
  @State private var sourceEditor: SourceEditor?
  @State private var completedSourceSave = false
  @State private var knowledgeChanged = false

  private enum Phase: Equatable {
    case ready, finding, opening, unavailable
    var isBusy: Bool { self == .finding || self == .opening }
  }
  private enum SearchMode: Hashable { case keyword, meaning }
  private enum QueryResult {
    case sources(WikiKnowledgeAnswer), knowledge(WikiKnowledgeLookup)
    var answer: WikiKnowledgeAnswer {
      switch self { case .sources(let answer): answer; case .knowledge(let lookup): lookup.answer }
    }
    var assertions: WikiKnowledgeAssertionInventory? {
      if case .knowledge(let lookup) = self { lookup.assertions } else { nil }
    }
  }
  private var answer: WikiKnowledgeAnswer? { result?.answer }
  private enum SourceEditor: String, Identifiable {
    case concept, assertion
    var id: String { rawValue }
  }
  private struct Session {
    let service: WikiSearchService
    let generation: Int
    let root: URL
  }
  private enum Sheet: Identifiable {
    case reading, information, source(FolioKnowledgeSourceSelection), concept(WikiKnowledgeEvidence)
    case assertion(WikiKnowledgeEvidence), assertions
    var id: String {
      switch self {
      case .reading: "reading"
      case .information: "information"
      case .source(let source): source.id.uuidString
      case .concept(let evidence): "concept:" + evidence.id
      case .assertion(let evidence): "assertion:" + evidence.id
      case .assertions: "assertions"
      }
    }
  }

  init(model: WikiAppModel, window: WikiWindowState? = nil, documentID: String? = nil, initialQuestion: String = "",
    selectionSource: WikiKnowledgeSource? = nil, onSelectEvidence: ((WikiKnowledgeEvidence) -> Void)? = nil) {
    self.model = model
    self.window = window
    self.documentID = documentID
    self.selectionSource = selectionSource; self.onSelectEvidence = onSelectEvidence
    _question = State(initialValue: initialQuestion)
  }

  private var canFind: Bool {
    phase == .ready && !writing && session.map(workspaceIsCurrent) == true
      && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  private var scopeTitle: String? {
    guard session.map(workspaceIsCurrent) == true, let snapshot = model.snapshot else { return nil }
    if let documentID { return snapshot.documents.first { $0.id == documentID }?.title ?? "선택한 자료" }
    return "\(snapshot.workspace.name) 전체"
  }

  public var body: some View {
    search.onDisappear { task?.cancel(); releaseResources() }
  }

  private var search: some View {
    NavigationStack {
      ScrollView {
        // This result is bounded (10 quotations and 20 assertions). Eager layout
        // keeps controls' accessibility bounds current when refresh replaces rows.
        VStack(alignment: .leading, spacing: 0) {
          if phase.isBusy || writing {
            ProgressView(writing ? "노트 저장 중…" : phase == .opening ? "원문 여는 중…" : "자료 찾는 중…")
              .padding(.vertical, 12).accessibilityIdentifier("knowledge-progress")
          }
          if let message { Text(message).padding(.vertical, 12).textSelection(.enabled) }
          if let answer, session.map(workspaceIsCurrent) == true { results(answer) }
        }
        .frame(maxWidth: 656, alignment: .leading).padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
      }
      .background(palette.paper).tint(palette.accent)
      .safeAreaInset(edge: .top, spacing: 0) { questionField }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if let answer, !answer.evidence.isEmpty, onSelectEvidence == nil, window != nil {
          saveButton(answer).buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 10)
            .background(palette.paper)
        }
      }
      .navigationTitle(onSelectEvidence == nil ? "자료 검색" : "근거 추가")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("닫기") { task?.cancel(); dismiss() }.disabled(writing)
        }
        ToolbarItem(placement: .primaryAction) {
          Menu("검색 옵션", systemImage: "ellipsis") {
            if model.session.hasMeaningSearch {
              Picker("검색 방식", selection: $searchMode) {
                Text("키워드로 찾기").tag(SearchMode.keyword)
                Text("뜻으로 찾기").tag(SearchMode.meaning)
              }
            }
            if onSelectEvidence == nil {
              Button("저장한 주장 모두 보기", systemImage: "text.book.closed") { sheet = .assertions }
                .accessibilityIdentifier("knowledge-saved-assertions")
            }
            Button("검색 정보", systemImage: "info.circle") { sheet = .information }
          }.labelStyle(.iconOnly).accessibilityIdentifier("knowledge-options")
            .disabled(phase.isBusy || writing)
        }
      }
      .interactiveDismissDisabled(writing)
      .task {
        let firstBinding = session == nil
        bindSession()
        if firstBinding, canFind { find() }
        else { questionFocused = answer == nil && phase == .ready }
      }
      .onChange(of: question) { _, _ in clearResult() }
      .onChange(of: searchMode) { _, _ in clearResult() }
      .onChange(of: model.workspaceGeneration) { _, _ in invalidate() }
      .onChange(of: model.openedSourceRoot) { _, _ in invalidate() }
      .onChange(of: model.hasOpenWorkspace) { _, open in if !open { invalidate() } }
      .sheet(item: $sheet, onDismiss: finishSourceSave) { destination in
        switch destination {
        case .reading:
          #if os(iOS)
          if let session, workspaceIsCurrent(session), let workspace = model.workspace,
            let answer, let make = model.makeReadingService {
            FolioReadingView(model: model, workspace: workspace, generation: session.generation,
              answer: answer, saved: result?.assertions?.records ?? [], make: make,
              onSaved: { knowledgeChanged = true; sheet = nil })
          }
          #endif
        case .information: informationView
        case .concept(let evidence):
          conceptView(evidence)
        case .assertion(let evidence):
          assertionView(evidence)
        case .assertions:
          FolioKnowledgeAssertionsView(model: model, documentID: documentID,
            onSaved: { knowledgeChanged = true })
        case .source(let selection):
          if let session, workspaceIsCurrent(session) {
            FolioKnowledgeSourceView(selection: selection,
              onSave: window != nil && onSelectEvidence == nil ? {
                if let answer { save(answer, evidence: selection.evidence, fromSource: true) }
              } : nil,
              onSaveAssertion: onSelectEvidence == nil ? { sourceEditor = .assertion } : nil,
              onConnectConcept: onSelectEvidence == nil ? { sourceEditor = .concept } : nil,
              isSaving: writing, message: message)
              .sheet(item: $sourceEditor, onDismiss: {
                // Close the editor before its source presentation. Cancellation
                // keeps the original page and view position without another read.
                if knowledgeChanged { sheet = nil }
              }) { editor in
                if workspaceIsCurrent(session) {
                  switch editor {
                  case .concept: conceptView(selection.evidence)
                  case .assertion: assertionView(selection.evidence)
                  }
                }
              }
          } else {
            ContentUnavailableView("자료함을 다시 열어 주세요", systemImage: "doc.richtext")
          }
        }
      }
    }
    .folioSheetSize(width: 700, height: 680)
    .tint(palette.accent)
  }

  private var questionField: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        TextField("자료에서 찾을 내용", text: $question, axis: .vertical)
          .focused($questionFocused).lineLimit(1...4).textFieldStyle(.roundedBorder)
          .submitLabel(.search).onSubmit(find).accessibilityIdentifier("knowledge-question")
        findButton
      }
      if let scopeTitle {
        HStack(alignment: .firstTextBaseline) {
          Text(scopeTitle).font(.subheadline).foregroundStyle(.secondary)
          if searchMode == .meaning {
            Button("뜻으로 찾기 · 해제") { searchMode = .keyword }
              .font(.subheadline).buttonStyle(.borderless)
          }
        }.fixedSize(horizontal: false, vertical: true)
      }
    }
    .disabled(phase.isBusy || writing || phase == .unavailable)
    .frame(maxWidth: 656).padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: .infinity)
    .background(palette.paper).overlay(alignment: .bottom) { Divider() }
  }

  private var findButton: some View {
    Button("찾기", action: find)
      .buttonStyle(.borderedProminent).disabled(!canFind).accessibilityIdentifier("knowledge-find")
      .frame(minHeight: 44)
  }

  private func conceptView(_ evidence: WikiKnowledgeEvidence) -> FolioKnowledgeConceptView {
    FolioKnowledgeConceptView(model: model, evidence: evidence,
      initialName: answer?.concepts?.choices.first { $0.id == answer?.concepts?.selectedConceptID }?.name ?? "",
      initialConceptID: answer?.concepts?.selectedConceptID, onSaved: { knowledgeChanged = true })
  }

  private func assertionView(_ evidence: WikiKnowledgeEvidence) -> FolioKnowledgeAssertionView {
    FolioKnowledgeAssertionView(model: model, focus: evidence, candidates: answer?.evidence ?? [evidence],
      conceptID: answer?.concepts?.selectedConceptID, corrections: result?.assertions?.records ?? [], onSaved: { knowledgeChanged = true })
  }

  @ViewBuilder private func results(_ answer: WikiKnowledgeAnswer) -> some View {
    let coverage = answer.coverage
    if let concepts = answer.concepts, concepts.isAmbiguous {
      VStack(alignment: .leading, spacing: 8) {
        Text("어떤 뜻으로 찾으세요?").font(.subheadline)
        ForEach(concepts.choices) { choice in
          Button {
            find(conceptID: choice.id)
          } label: {
            VStack(alignment: .leading, spacing: 3) {
              Text(choice.name + (choice.domain.isEmpty ? "" : " · " + choice.domain))
              if !choice.sourceTitle.isEmpty { Text(choice.sourceTitle).font(.caption).foregroundStyle(.secondary) }
            }
          }.buttonStyle(.bordered)
        }
      }.padding(.vertical, 12)
    }
    if let concepts = answer.concepts, concepts.choices.count > 1,
      let selected = concepts.choices.first(where: { $0.id == concepts.selectedConceptID }) {
      HStack {
        Text(selected.name + (selected.domain.isEmpty ? "" : " · " + selected.domain))
        Spacer()
        Button("다른 뜻 선택") { find(conceptID: nil) }
      }.font(.subheadline).padding(.vertical, 12)
    }
    if !coverage.complete || (answer.semanticUsed && !coverage.semanticComplete)
      || answer.concepts?.complete == false || result?.assertions?.complete == false {
      Label(coverage.unreadablePages > 0 ? "읽지 못한 PDF 페이지가 있습니다." : "일부 자료나 지식 연결만 확인했습니다.",
        systemImage: "exclamationmark.circle")
        .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
    }
    if let assertions = result?.assertions {
      if !assertions.records.isEmpty {
        Text("저장한 주장").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10)
        ForEach(assertions.records, id: \.assertion.id) { record in
          FolioKnowledgeAssertionRow(assertion: record.assertion, onOpen: open)
            .padding(.vertical, 10).accessibilityIdentifier("knowledge-assertion-" + record.assertion.id)
            .disabled(phase.isBusy || writing)
        }
      }
    }
    let visible = answer.evidence.filter { selectionSource == nil || $0.source == selectionSource }
    if visible.isEmpty, result?.assertions?.records.isEmpty != false, answer.concepts?.isAmbiguous != true {
      let partial = !coverage.complete || (answer.semanticUsed && !coverage.semanticComplete)
        || answer.concepts?.complete == false || result?.assertions?.complete == false
      ContentUnavailableView(partial ? "확인한 범위에 일치하는 근거가 없습니다" : "관련 근거를 찾지 못했습니다",
        systemImage: "text.magnifyingglass", description: Text(model.session.hasMeaningSearch
          ? "검색어를 바꾸거나 검색 옵션에서 ‘뜻으로 찾기’를 선택하세요." : "검색어를 바꿔 주세요."))
      if documentID == nil, onSelectEvidence == nil, selectionSource == nil, let window {
        Button("내 생각과 지식에서 찾기", systemImage: "lightbulb") {
          guard let session, workspaceIsCurrent(session) else { return }
          window.continueSearchInKnowledge(answer.question)
          dismiss()
        }
        .frame(minHeight: 44).accessibilityIdentifier("knowledge-search-personal")
      }
    } else if !visible.isEmpty {
      Text("원문 근거 \(visible.count)개").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10)
      #if os(iOS)
      if model.makeReadingService != nil, onSelectEvidence == nil, answer.concepts?.isAmbiguous != true {
        Button("근거로 묻기", systemImage: "text.bubble") { sheet = .reading }
          .buttonStyle(.bordered).disabled(phase.isBusy || writing).accessibilityIdentifier("knowledge-ask")
      }
      #endif
      Divider()
      ForEach(visible) { evidence in evidenceRow(evidence) }
    }
  }

  private func saveButton(_ answer: WikiKnowledgeAnswer) -> some View {
    Button { save(answer) } label: {
      Label(answer.evidence.count == 1 ? "이 인용을 노트로 저장" : "인용 \(answer.evidence.count)개를 노트로 저장", systemImage: "square.and.pencil")
        .frame(maxWidth: 656, minHeight: 32)
    }
      .disabled(phase.isBusy || writing || model.isBusy)
      .accessibilityIdentifier("knowledge-save")
  }

  private func evidenceRow(_ evidence: WikiKnowledgeEvidence) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(verbatim: evidence.text).font(.body).lineSpacing(5)
        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Button { open(evidence) } label: {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(evidence.source.title + " · " + evidence.displayLocation).fontWeight(.semibold)
              .multilineTextAlignment(.leading)
            Image(systemName: "arrow.up.right.square").font(.caption)
          }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
        }
        .font(.callout).disabled(phase.isBusy || writing)
        .accessibilityHint("원문 위치를 엽니다.")
        .accessibilityIdentifier("knowledge-source-" + evidence.id)
        if let onSelectEvidence {
          Button { onSelectEvidence(evidence); dismiss() } label: {
            Label("추가", systemImage: "plus").frame(minWidth: 44, minHeight: 44).contentShape(.rect)
          }
            .disabled(phase.isBusy || writing).accessibilityIdentifier("knowledge-select-" + evidence.id)
        } else {
          if let answer, answer.evidence.count > 1, window != nil {
            Button("인용 저장", systemImage: "bookmark") { save(answer, evidence: evidence) }
              .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
              .accessibilityIdentifier("knowledge-save-" + evidence.id)
              .disabled(phase.isBusy || writing || model.isBusy)
          }
          Menu {
          Button("주장 저장", systemImage: "text.quote") { sheet = .assertion(evidence) }
          Button("용어 연결", systemImage: "link") { sheet = .concept(evidence) }
        } label: {
          Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("근거 추가 작업")
        .accessibilityIdentifier("knowledge-evidence-options-" + evidence.id)
        .disabled(phase.isBusy || writing)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 16).padding(.top, 6)
    .overlay(alignment: .bottom) { Divider() }
  }

  private var informationView: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text("원문 인용과 저장한 주장을 구분합니다. 개인 작성·모델 제안·해석은 사실의 자동 인증이 아닙니다.")
          Text(model.session.hasMeaningSearch
            ? "키워드는 입력한 단어를, 뜻은 비슷한 한국어·영어 표현을 찾습니다."
            : "입력한 단어와 연결한 용어로 찾습니다.")
          Text("‘스캔 인식’은 이미지에서 읽은 글자입니다. 수치와 수식 기호는 원문에서 확인할 수 있습니다.")
          if let answer {
            let coverage = answer.coverage
            Text("자료 \(coverage.sourceCount)개 · 구간 \(coverage.blockCount)개")
            if !coverage.diagnostics.isEmpty {
              DisclosureGroup("확인하지 못한 자료") {
                ForEach(Array(coverage.diagnostics.enumerated()), id: \.offset) { item in
                  Text(item.element).font(.callout).textSelection(.enabled).padding(.vertical, 4)
                }
              }
            }
            if let concepts = answer.concepts, !concepts.complete {
              Text("일부 용어 연결을 확인하지 못했습니다. 원문 검색 결과는 유지됩니다.")
              ForEach(Array(concepts.diagnostics.enumerated()), id: \.offset) { item in
                Text(item.element).font(.callout).textSelection(.enabled)
              }
            }
          }
          if let assertions = result?.assertions, !assertions.diagnostics.isEmpty {
            DisclosureGroup("확인하지 못한 주장") {
              ForEach(Array(assertions.diagnostics.enumerated()), id: \.offset) { item in
                Text(item.element).font(.callout).textSelection(.enabled).padding(.vertical, 4)
              }
            }
          }
          if let detail { Text(detail).font(.caption.monospaced()).textSelection(.enabled) }
        }.padding(24)
      }
      .navigationTitle("자료 검색 정보")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { sheet = nil } } }
    }.folioSheetSize(width: 540, height: 420)
  }

  private func isCurrent(_ captured: Session) -> Bool {
    !Task.isCancelled && workspaceIsCurrent(captured)
  }

  private func workspaceIsCurrent(_ captured: Session) -> Bool {
    model.hasOpenWorkspace && model.workspaceGeneration == captured.generation
      && model.openedSourceRoot == captured.root
  }

  private func bindSession() {
    guard session == nil, phase == .ready else { return }
    guard let service = model.session.service, let root = model.openedSourceRoot,
      model.hasOpenWorkspace else { invalidate(); return }
    session = Session(service: service, generation: model.workspaceGeneration, root: root)
  }

  private func find() { find(conceptID: nil) }

  private func find(conceptID: String?) {
    guard canFind else { return }
    let submitted = question.trimmingCharacters(in: .whitespacesAndNewlines)
    let useSemantic = searchMode == .meaning
    questionFocused = false
    clearResult()
    run(.finding) { captured in
      let found: QueryResult
      if onSelectEvidence != nil {
        found = .sources(try await captured.service.knowledgeAnswer(submitted, documentID: documentID,
          useSemantic: useSemantic, conceptID: conceptID))
      } else {
        found = .knowledge(try await captured.service.knowledgeLookup(submitted, documentID: documentID,
          useSemantic: useSemantic, conceptID: conceptID))
      }
      guard isCurrent(captured) else { return }
      result = found
    }
  }

  private func open(_ evidence: WikiKnowledgeEvidence) {
    run(.opening) { captured in
      let selection = try await FolioKnowledgeSourceSelection.load(evidence, in: captured.service.workspace)
      guard isCurrent(captured) else { return }
      sheet = .source(selection)
    }
  }

  private func run(_ next: Phase, action: @escaping @MainActor (Session) async throws -> Void) {
    guard !phase.isBusy, !writing, let captured = session, isCurrent(captured) else { return }
    let intent = UUID()
    operation = intent; phase = next; message = nil; detail = nil
    task = Task { @MainActor in
      do { try await action(captured) }
      catch {
        guard operation == intent, isCurrent(captured) else { return }
        switch error {
        case WikiError.changedSource:
          result = nil
          message = "원문이 바뀌었습니다. 다시 찾아 주세요."
        case WikiError.invalidSource(let reason) where next == .finding:
          message = reason
        case WikiError.unavailable(let reason):
          message = reason
        case WikiSemanticEmbeddingError.tokenBudget:
          message = error.localizedDescription
        case let failure as any LocalizedError:
          message = failure.errorDescription ?? "자료를 확인하지 못했습니다. 다시 찾아 주세요."
        default:
          message = "자료를 확인하지 못했습니다. 다시 찾아 주세요."
        }
        detail = String(describing: error)
      }
      guard operation == intent, isCurrent(captured) else { return }
      phase = .ready; task = nil
    }
  }

  private func save(_ answer: WikiKnowledgeAnswer, evidence: WikiKnowledgeEvidence? = nil, fromSource: Bool = false) {
    guard let window, !phase.isBusy, !writing, !model.isBusy, let captured = session, isCurrent(captured) else { return }
    writing = true; message = nil
    task = Task { @MainActor in
      defer { writing = false }
      let selection = evidence.map {
        WikiKnowledgeAnswer(question: answer.question, evidence: [$0], coverage: answer.coverage,
          semanticUsed: answer.semanticUsed, documentID: answer.documentID, concepts: answer.concepts)
      } ?? answer
      let saved = await model.saveKnowledgeAnswer(selection, in: window)
      guard isCurrent(captured) else { return }
      if saved {
        if fromSource { completedSourceSave = true; sheet = nil }
        else { dismiss() }
      }
      else { message = model.message ?? "지금은 노트를 저장할 수 없습니다. 잠시 후 다시 시도해 주세요." }
      task = nil
    }
  }

  private func invalidate() {
    task?.cancel(); task = nil; operation = UUID(); releaseResources()
    completedSourceSave = false; knowledgeChanged = false
    result = nil; sourceEditor = nil; sheet = nil; session = nil
    phase = .unavailable; message = "자료함이 닫혔거나 바뀌었습니다. 다시 열어 주세요."; detail = nil
  }

  private func clearResult() {
    result = nil; message = nil; detail = nil
  }

  private func finishSourceSave() {
    if completedSourceSave {
      completedSourceSave = false
      dismiss()
    } else if knowledgeChanged {
      knowledgeChanged = false
      find(conceptID: answer?.concepts?.selectedConceptID)
    }
  }

  private func releaseResources() {
    guard let service = session?.service else { return }
    Task { await service.releaseKnowledgeResources() }
  }
}

/// Quotations, concepts and assertions open the same admitted in-memory source snapshot.
struct FolioKnowledgeSourceSelection: Identifiable {
  enum Content {
    case pdf(WikiKnowledgePDFPreview)
    case markdown(WikiDocument, sectionID: String, location: String)
  }
  let id = UUID()
  let title: String
  let content: Content
  let evidence: WikiKnowledgeEvidence

  static func load(_ evidence: WikiKnowledgeEvidence, in workspace: WikiWorkspace) async throws -> Self {
    let content: Content
    if evidence.source.kind == .pdf { content = .pdf(try await workspace.previewKnowledgePDF(evidence)) }
    else if let reference = evidence.markdownReference {
      content = .markdown(try await workspace.previewKnowledgeMarkdown(evidence),
        sectionID: reference.sectionID, location: evidence.displayLocation)
    } else { throw WikiError.changedSource }
    return .init(title: evidence.source.title, content: content, evidence: evidence)
  }
}

struct FolioKnowledgeSourceView: View {
  let selection: FolioKnowledgeSourceSelection
  var onSave: (() -> Void)? = nil
  var onSaveAssertion: (() -> Void)? = nil
  var onConnectConcept: (() -> Void)? = nil
  var isSaving = false
  var message: String? = nil
  @Environment(\.folioPalette) private var palette
  var body: some View {
    Group {
      switch selection.content {
      case .pdf(let preview): FolioKnowledgePDFView(preview: preview, title: selection.title)
      case .markdown(let document, let sectionID, let location):
        FolioKnowledgeMarkdownView(document: document, sectionID: sectionID, location: location)
      }
    }
    .disabled(isSaving)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if onSave != nil || onSaveAssertion != nil || onConnectConcept != nil {
        VStack(alignment: .leading, spacing: 8) {
          if let message { Text(message).font(.callout).textSelection(.enabled) }
          HStack(spacing: 8) {
            if let onSave {
              Button(action: onSave) {
                Label(isSaving ? "저장 중…" : "이 인용을 노트로 저장", systemImage: "bookmark")
                  .frame(maxWidth: .infinity, minHeight: 32)
              }.buttonStyle(.borderedProminent).disabled(isSaving)
                .accessibilityIdentifier("knowledge-source-save")
            }
            if onSaveAssertion != nil || onConnectConcept != nil {
              Menu {
                if let onSaveAssertion { Button("주장 저장", systemImage: "text.quote", action: onSaveAssertion) }
                if let onConnectConcept { Button("용어 연결", systemImage: "link", action: onConnectConcept) }
              } label: {
                Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
              }.accessibilityLabel("이 원문으로 저장").accessibilityIdentifier("knowledge-source-actions")
                .disabled(isSaving)
            }
          }
        }.frame(maxWidth: 656).padding(.horizontal, 20).padding(.vertical, 10)
          .frame(maxWidth: .infinity).background(palette.paper)
      }
    }
    .interactiveDismissDisabled(isSaving)
    .tint(palette.accent)
  }
}

/// An admitted Markdown snapshot is read in place over the query or saved note.
struct FolioKnowledgeMarkdownView: View {
  let document: WikiDocument
  let location: String
  @State private var anchor: String?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.folioPalette) private var palette

  init(document: WikiDocument, sectionID: String, location: String) {
    self.document = document
    self.location = location
    _anchor = State(initialValue: sectionID)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 22) {
          let titleSectionID = document.sections.first { $0.headingPath == [document.title] }?.id
          Text(document.title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
          ForEach(document.sections) { section in
            let source = section.range.startLine == 1 ? FolioEditorContent(source: section.sourceText).body : section.sourceText
            WikiMarkdownReader(source: source, titleToOmit: section.id == titleSectionID ? document.title : nil)
              .lineSpacing(5).id(section.id)
          }
        }.scrollTargetLayout().frame(maxWidth: 660, alignment: .leading)
          .padding(20).frame(maxWidth: .infinity)
      }
      .scrollPosition(id: $anchor, anchor: .top)
      .background(palette.paper)
      .navigationTitle("원문 · \(location)")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
    }.folioSheetSize(width: 700, height: 680)
  }

}

/// PDFKit only receives a verified in-memory snapshot, never an original file URL.
struct FolioKnowledgePDFView: View {
  let preview: WikiKnowledgePDFPreview
  var title: String? = nil
  @Environment(\.dismiss) private var dismiss
  @State private var document: PDFDocument?
  @State private var loaded = false

  var body: some View {
    NavigationStack {
      Group {
        if let document, let page = document.page(at: preview.pageIndex) {
          FolioKnowledgePDFCanvas(document: document, page: page, bounds: preview.bounds)
        } else if !loaded {
          ProgressView("원문 여는 중…")
        } else {
          ContentUnavailableView("페이지를 열지 못했습니다", systemImage: "doc.richtext",
            description: Text("자료에서 근거를 다시 찾아주세요."))
        }
      }
      .navigationTitle(title.map { $0 + " · PDF \(preview.pageIndex + 1)쪽" } ?? "PDF \(preview.pageIndex + 1)쪽")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .safeAreaInset(edge: .top, spacing: 0) {
        if preview.usesOCR {
          Text("스캔 인식 · 글자와 기호는 원문에서 확인하세요.")
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 8).background(.background)
        }
      }
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
      .task {
        guard !loaded else { return }
        document = FolioKnowledgePDFCanvas.snapshot(preview)
        loaded = true
      }
    }.folioSheetSize(width: 860, height: 760)
  }
}

struct FolioKnowledgePDFCanvas {
  let document: PDFDocument
  let page: PDFPage
  let bounds: [WikiPDFBounds]

  @MainActor static func snapshot(_ preview: WikiKnowledgePDFPreview) -> PDFDocument? {
    guard let document = PDFDocument(data: preview.data), let page = document.page(at: preview.pageIndex) else { return nil }
    let crop = page.bounds(for: .cropBox)
    for bound in preview.bounds {
      guard bound.isNormalized else { continue }
      let rect = CGRect(x: crop.minX + CGFloat(bound.x) * crop.width,
        y: crop.minY + CGFloat(bound.y) * crop.height,
        width: CGFloat(bound.width) * crop.width, height: CGFloat(bound.height) * crop.height)
      let annotation = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
      annotation.color = .systemYellow.withAlphaComponent(0.35)
      page.addAnnotation(annotation)
    }
    return document
  }

  @MainActor private func configure(_ view: PDFView) {
    view.autoScales = true
    #if os(iOS)
    view.displayMode = .singlePage
    view.usePageViewController(true)
    #else
    view.displayMode = .singlePageContinuous
    #endif
    view.displayBox = .cropBox
    view.document = document
  }

  @MainActor private func position(_ view: PDFView) {
    view.go(to: page)
    if let first = bounds.first(where: \.isNormalized) {
      let crop = page.bounds(for: .cropBox)
      let point = CGPoint(x: crop.minX + CGFloat(first.x) * crop.width,
        y: crop.minY + CGFloat(min(1, first.y + first.height)) * crop.height)
      view.go(to: PDFDestination(page: page, at: point))
    }
  }
}

#if os(macOS)
extension FolioKnowledgePDFCanvas: NSViewRepresentable {
  func makeNSView(context: Context) -> PDFView {
    let view = PDFView()
    configure(view)
    position(view)
    return view
  }
  func updateNSView(_ view: PDFView, context: Context) {}
}
#else
extension FolioKnowledgePDFCanvas: UIViewRepresentable {
  func makeUIView(context: Context) -> PDFView {
    let view = AnchoredPDFView()
    configure(view)
    view.initialPosition = { view in position(view) }
    return view
  }
  func updateUIView(_ view: PDFView, context: Context) {}
}

/// PDFKit lays out and autosizes its scroll view after makeUIView.
/// Navigate after that first layout so autosizing cannot reset the cited page.
private final class AnchoredPDFView: PDFView {
  var initialPosition: ((PDFView) -> Void)?

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil, initialPosition != nil { setNeedsLayout() }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard window != nil, !bounds.isEmpty, let initialPosition else { return }
    self.initialPosition = nil
    Task { @MainActor [weak self] in
      guard let self, window != nil else { return }
      self.layoutIfNeeded()
      initialPosition(self)
    }
  }
}
#endif

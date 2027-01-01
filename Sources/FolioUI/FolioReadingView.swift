#if os(iOS)
import FolioKnowledge
import FolioKnowledgeApple
import Foundation
import SafariServices
import SwiftUI

struct FolioReadingView: View {
  let model: WikiAppModel
  let workspace: WikiWorkspace
  let generation: Int
  let answer: WikiKnowledgeAnswer
  let saved: [WikiKnowledgeAssertionRecord]
  let onSaved: () -> Void
  @Environment(\.folioPalette) private var palette
  @Environment(\.dismiss) private var dismiss
  @State private var service: any FolioReadingService
  @State private var question: String
  @State private var selected: Set<String>
  @State private var showingOptions = false
  @State private var checkedHost = false
  @State private var device = false
  @State private var email = ""
  @State private var models: [(id: String, name: String)] = []
  @State private var modelID = ""
  @State private var task: Task<Void, Never>?
  @State private var notice: String?
  @State private var confirmRegistration = false
  @State private var browser: Login?
  @State private var source: FolioKnowledgeSourceSelection?
  @State private var proposal: Proposal?
  @State private var reviewing = false
  @State private var held = false

  private struct Login: Identifiable { let id: URL }
  private struct Proposal {
    let text: String
    let origin: KnowledgeProvenance
    let citations: [(source: WikiKnowledgeEvidence, quote: String)]
    var evidence: [WikiKnowledgeEvidence] { citations.map(\.source) }
  }

  init(model: WikiAppModel, workspace: WikiWorkspace, generation: Int, answer: WikiKnowledgeAnswer,
    saved: [WikiKnowledgeAssertionRecord], make: () -> any FolioReadingService, onSaved: @escaping () -> Void) {
    self.model = model; self.workspace = workspace; self.generation = generation
    self.answer = answer; self.saved = saved; self.onSaved = onSaved
    _service = State(initialValue: make())
    _question = State(initialValue: answer.question)
    _selected = State(initialValue: Set(answer.evidence.prefix(1).map(\.id)))
  }

  private var chosen: [WikiKnowledgeEvidence] { answer.evidence.filter { selected.contains($0.id) } }
  private var current: Bool { model.hasOpenWorkspace && model.workspaceGeneration == generation }
  private var busy: Bool { task != nil }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          if proposal != nil, held {
            Text(verbatim: question).font(.headline)
            Text("이 화면을 닫기 전까지 검토를 보류합니다.").foregroundStyle(.secondary)
            Button("다시 검토") { held = false }.buttonStyle(.borderedProminent)
          } else if let proposal {
            result(proposal)
          } else {
            TextField("궁금한 점", text: $question, axis: .vertical)
              .font(.title3.weight(.medium)).lineLimit(1...8)
              .accessibilityLabel("질문").accessibilityIdentifier("knowledge-question-review")
            VStack(alignment: .leading, spacing: 12) {
              Button { showingOptions = true } label: {
                HStack {
                  Text(chosen.isEmpty ? "원문 선택" : "선택한 원문 · \(chosen.count)")
                  Spacer()
                  Image(systemName: "slider.horizontal.3")
                }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
              }.accessibilityLabel("원문과 모델 변경")
              ForEach(chosen) { item in
                passage(item).frame(maxWidth: .infinity, alignment: .leading)
                  .padding(18).background(palette.surface, in: RoundedRectangle(cornerRadius: 18))
              }
            }
          }
        }.foregroundStyle(palette.text).frame(maxWidth: 640, alignment: .leading)
          .padding(22).frame(maxWidth: .infinity)
      }
      .background(palette.paper)
      .tint(palette.accent)
      .disabled(busy)
      .scrollDismissesKeyboard(.interactively)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(spacing: 10) {
          if proposal == nil { submission.disabled(busy) }
          if let notice {
            HStack(alignment: .top) {
              Text(notice).font(.callout).accessibilityIdentifier("knowledge-ask-notice")
              Spacer(minLength: 4)
              Button("확인") { self.notice = nil }
            }
          }
        }
        .padding(.horizontal).padding(.vertical, proposal == nil || notice != nil ? 12 : 0)
        .background(palette.paper)
      }
      .navigationTitle(proposal == nil ? "근거로 묻기" : "답변").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          if busy { Button("취소") { task?.cancel() } } else { Button("닫기") { dismiss() } }
        }
        if busy { ToolbarItem(placement: .confirmationAction) { ProgressView() } }
      }
      .sheet(isPresented: $showingOptions) { options }
      .sheet(item: $browser) { login in
        ReadingBrowser(url: login.id, cancel: { task?.cancel() }).interactiveDismissDisabled()
      }
      .sheet(item: $source) { FolioKnowledgeSourceView(selection: $0) }
      .sheet(isPresented: $reviewing) {
        if current, let proposal, let focus = proposal.evidence.first {
          FolioKnowledgeAssertionView(model: model, focus: focus, candidates: proposal.evidence,
            useAllInitialEvidence: true, proposal: (proposal.text, proposal.origin),
            corrections: saved, onSaved: onSaved)
        }
      }
      .alert("ChatGPT에 Folio를 등록할까요?", isPresented: $confirmRegistration) {
        Button("새로 등록") { connect(allowRegistration: true) }
        Button("취소", role: .cancel) {}
      } message: {
        Text("이 앱에 저장된 연결이 없습니다. 다른 앱에 연결된 Runo가 있다면 ChatGPT에 별도 연결이 생깁니다.")
      }
      .task {
        guard !service.ownsLogin, !checkedHost else { return }
        checkedHost = true
        connect()
      }
      .interactiveDismissDisabled(busy)
      .onChange(of: model.workspaceGeneration) { _, _ in task?.cancel(); dismiss() }
      .onDisappear { if browser == nil { task?.cancel() } }
    }
  }

  private func passage(_ item: WikiKnowledgeEvidence) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(verbatim: item.source.title + " · " + item.displayLocation).font(.caption).foregroundStyle(.secondary)
      Text(verbatim: item.text).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("knowledge-passage")
    }
  }

  private var canSubmit: Bool {
    current && !busy && (device || !modelID.isEmpty) && (1...3).contains(chosen.count)
      && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  @ViewBuilder private var submission: some View {
    if device || !modelID.isEmpty {
      Group {
        if device {
          Text("기기에서만 처리합니다. 수치와 예외는 원문과 대조하세요.")
        } else {
          Text("질문과 원문 \(chosen.count)개를 OpenAI에 보냅니다. 구독 한도에 포함됩니다.")
        }
      }
      .font(.footnote).foregroundStyle(.secondary)
      Button(action: ask) {
        Text("보내기").font(.headline)
          .foregroundStyle(palette.onAccent).frame(maxWidth: 600, minHeight: 28)
      }
      .buttonStyle(.borderedProminent).controlSize(.large).tint(palette.accent)
      .disabled(!canSubmit)
      .accessibilityIdentifier("knowledge-ask-submit")
    } else if busy {
      Text("ChatGPT 연결 확인 중").foregroundStyle(.secondary)
    } else if service.ownsLogin {
      Button("Continue with ChatGPT") { connect() }.buttonStyle(.borderedProminent)
    } else {
      Text("Runo 설정에서 ChatGPT 연결을 확인하세요.").font(.callout)
      Button("연결 다시 확인") { connect() }
    }
  }

  private var options: some View {
    NavigationStack {
      Form {
        Section("답변 방식") {
          Picker("모델", selection: $device) {
            Text("ChatGPT").tag(false)
            Text("이 기기").tag(true)
          }.pickerStyle(.segmented)
          if device {
            Text("긴 질문이나 여러 원문을 비교할 때 조건과 부정을 놓칠 수 있습니다.").font(.footnote)
          } else {
            if !models.isEmpty {
              Text(verbatim: email)
              Picker("사용 모델", selection: $modelID) {
                ForEach(models, id: \.id) { Text(verbatim: $0.name).tag($0.id) }
              }
              Button("모델 목록 새로고침") { showingOptions = false; connect() }
            }
            if service.ownsLogin {
              Button("이 기기에서 로그아웃") { showingOptions = false; signOut() }
            }
          }
        }
        Section("원문 선택 · 최대 3개") {
          ForEach(answer.evidence) { item in
            Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { included in
              if included { selected.insert(item.id) } else { selected.remove(item.id) }
            })) { passage(item) }
            .disabled(selected.count >= 3 && !selected.contains(item.id))
          }
        }
      }
      .navigationTitle("원문과 모델").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("완료") { showingOptions = false }
        }
      }
    }
  }

  private func signOut() {
    guard service.ownsLogin else { return }
    perform {
      email = ""; models = []; modelID = ""
      do {
        try await service.disconnect()
        notice = "로그아웃했습니다. 다음 로그인에는 기존 앱 등록을 사용합니다."
      } catch {
        notice = "연결 해제를 확인하지 못했습니다. ChatGPT 설정에서 연결 상태를 확인하세요."
      }
    }
  }

  private func connect(allowRegistration: Bool = false) {
    perform {
      let standalone = service.ownsLogin
      if standalone && !allowRegistration {
        let registered = try await service.hasRegistration()
        try Task.checkCancellation()
        guard registered else { confirmRegistration = true; return }
      }
      let preferred = modelID
      email = ""; models = []; modelID = ""
      let info = try await service.connect(allowRegistration: standalone && allowRegistration) { url in
        if standalone && current && !Task.isCancelled { browser = Login(id: url) }
      }
      try Task.checkCancellation()
      guard current else { return }
      models = info.models
      email = info.email
      modelID = models.first { $0.id == preferred }?.id ?? models.first?.id ?? ""
    }
  }

  @ViewBuilder private func result(_ value: Proposal) -> some View {
    Text("모델의 해석").font(.caption).foregroundStyle(.secondary)
    Text(verbatim: value.text).font(.title3.weight(.medium)).lineSpacing(5)
      .textSelection(.enabled).accessibilityIdentifier("knowledge-answer")
    Label(device ? "이 기기" : "ChatGPT", systemImage: device ? "iphone" : "cloud")
      .font(.caption).foregroundStyle(palette.muted).accessibilityIdentifier("knowledge-answer-provider")
    ForEach(value.citations, id: \.source.id) { citation in
      VStack(alignment: .leading, spacing: 12) {
        Text("원문 인용").font(.caption).foregroundStyle(.secondary)
        Text(verbatim: citation.quote).lineSpacing(4).textSelection(.enabled)
          .accessibilityIdentifier("knowledge-answer-quote")
        Button {
          perform {
            let preview = try await FolioKnowledgeSourceSelection.load(citation.source, in: workspace)
            try Task.checkCancellation()
            if current { source = preview }
          }
        } label: {
          HStack {
            Text(verbatim: citation.source.source.title + " · " + citation.source.displayLocation)
            Spacer()
            Image(systemName: "arrow.up.right")
          }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("knowledge-answer-source")
      }
      .padding(18).background(palette.surface, in: RoundedRectangle(cornerRadius: 18))
    }
    HStack {
      Button("보류") { held = true }
      Button("거절", role: .destructive) { proposal = nil; notice = "저장하지 않았습니다. 질문을 수정할 수 있습니다." }
      Spacer()
      Button("주장 검토하기") { reviewing = true }.buttonStyle(.borderedProminent)
    }.font(.subheadline).frame(minHeight: 44)
  }

  private func ask() {
    guard canSubmit else { return }
    let selection = chosen
    let request = question
    let target = device ? nil : modelID
    let workspace = workspace, model = model, generation = generation
    perform {
      let response = try await service.read(question: request, evidence: selection, in: workspace, modelID: target, attachments: []) {
        try Task.checkCancellation()
        guard await MainActor.run(body: { model.hasOpenWorkspace && model.workspaceGeneration == generation })
        else { throw WikiError.changedSource }
      }
      try Task.checkCancellation()
      let indices = response.citations.map(\.index)
      guard current, !indices.isEmpty, indices.allSatisfy(selection.indices.contains),
        Set(indices).count == indices.count else { throw WikiError.changedSource }
      proposal = Proposal(text: response.statement,
        origin: try KnowledgeProvenance(origin: .modelProposal, providerID: response.producer, inputDigest: response.digest).validated(),
        citations: response.citations.map { (selection[$0.index], $0.quote) })
    }
  }

  private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
    guard !busy, current else { return }
    notice = nil
    task = Task { @MainActor in
      defer { task = nil; browser = nil }
      do { try await operation() }
      catch {
        guard current, !Task.isCancelled else { return }
        if case WikiError.changedSource = error { notice = "원문이 변경되었습니다. 다시 검색해 주세요." }
        else { notice = (error as? any LocalizedError)?.errorDescription ?? "처리하지 못했습니다. 입력은 그대로 남아 있습니다." }
      }
    }
  }
}

/// Keep the host in the foreground for the open-source client's loopback callback.
private struct ReadingBrowser: UIViewControllerRepresentable {
  let url: URL
  let cancel: () -> Void
  final class Coordinator: NSObject, SFSafariViewControllerDelegate {
    let cancel: () -> Void
    init(cancel: @escaping () -> Void) { self.cancel = cancel }
    func safariViewControllerDidFinish(_ controller: SFSafariViewController) { cancel() }
  }
  func makeCoordinator() -> Coordinator { Coordinator(cancel: cancel) }
  func makeUIViewController(context: Context) -> SFSafariViewController {
    let view = SFSafariViewController(url: url)
    view.delegate = context.coordinator
    return view
  }
  func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
#endif

import FolioKnowledge
import FolioKnowledgeApple
import SwiftUI

struct FolioKnowledgeSuggestionsView: View {
  let model: WikiAppModel
  let window: WikiWindowState
  let documentID: String
  let revision: String
  @Environment(\.dismiss) private var dismiss
  @State private var sources: [WikiKnowledgeSource] = []
  @State private var selected: String?
  @State private var review: WikiKnowledgeSuggestionReview?
  @State private var candidate: WikiKnowledgeSuggestion?
  @State private var reviewingTables = false
  @State private var message: String?
  @State private var generationError: String?
  @State private var work: Task<Void, Never>?
  @State private var reviewReloadID = UUID()
  @State private var automatic = false

  var body: some View {
    NavigationStack {
      List {
        if sources.count > 1 {
          Picker("원본", selection: $selected) {
            ForEach(sources) { Text($0.title).tag(Optional($0.id)) }
          }.disabled(work != nil)
        }
        if let review {
          Section {
            if review.totalSections > 0 {
              Text("확인한 범위 \(review.processedSections) / \(review.totalSections)")
                .foregroundStyle(.secondary)
            }
            if review.source.kind == .pdf {
              Button("표 근거 검토", systemImage: "tablecells") { reviewingTables = true }
                .disabled(work != nil)
                .accessibilityIdentifier("knowledge-table-review")
            }
            if review.finished && review.incomplete {
              Text("일부 페이지 또는 구간에서 제안을 만들지 못했습니다.").foregroundStyle(.secondary)
            }
            if !review.finished, model.knowledgeSuggestionProvider != nil {
              Button(review.totalSections > 0 ? "계속 찾기" : "개념·관계 찾기", systemImage: "sparkle") { generate(review.source) }
                .disabled(work != nil)
                .accessibilityIdentifier("knowledge-generate")
            }
            if work != nil {
              ProgressView("원문에서 개념과 관계를 찾는 중")
              Button("중단") { work?.cancel() }
            }
            if review.candidates.isEmpty && review.finished { Text("검토할 제안이 없습니다.") }
          }
          candidates(review.candidates.filter { $0.concept != nil }, title: "개념")
          candidates(review.candidates.filter { $0.relation != nil }, title: "관계")
        }
        if let message = message ?? generationError {
          Text(message).foregroundStyle(.secondary)
          Button("다시 불러오기") {
            generationError = nil
            Task { await loadSources() }
          }
        } else if let message = model.knowledgeSuggestionMessage {
          Text(message).foregroundStyle(.secondary)
        }
        if model.knowledgeSuggestionProvider != nil {
          Toggle("이 자료함에서 저장한 문서 자동 분석", isOn: $automatic)
            .onChange(of: automatic) { _, value in
              if model.automaticKnowledgeSuggestions != value { model.automaticKnowledgeSuggestions = value }
            }
        }
      }
      .navigationTitle("개념·관계 제안")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
      .sheet(item: $candidate) { candidate in
        if let review {
          FolioKnowledgeSuggestionReviewView(model: model, source: review.source, suggestion: candidate,
            candidates: review.candidates) { updated in
            self.review = updated
            window.knowledgeRefreshID = UUID()
            self.candidate = nil
          }
        }
      }
      .sheet(isPresented: $reviewingTables) {
        if let review {
          FolioKnowledgePDFTablesView(model: model, source: review.source) { window.knowledgeRefreshID = UUID() }
        }
      }
    }
    .task(id: revision + model.knowledgeSuggestionRefreshID.uuidString) { await loadSources() }
    .task(id: reviewReloadID) { await loadSelectedSource() }
    .onChange(of: selected) { _, _ in generationError = nil; reviewReloadID = UUID() }
    .onChange(of: model.workspaceGeneration) { _, _ in dismiss() }
    .onChange(of: model.hasOpenWorkspace) { _, open in if !open { dismiss() } }
    .onDisappear { work?.cancel() }
    .folioSheetSize(width: 660, height: 690)
  }

  private func candidates(_ items: [WikiKnowledgeSuggestion], title: String) -> some View {
    Section(title) {
      ForEach(items.filter { $0.state != .rejected }) { item in
        Button { candidate = item } label: {
          VStack(alignment: .leading, spacing: 5) {
            Text(item.concept?.name ?? item.relation?.predicate.label ?? "")
            Text(item.evidence.text).lineLimit(2).font(.callout).foregroundStyle(.secondary)
            Text(item.evidence.displayLocation + (item.state == .accepted ? " · 채택" : ""))
              .font(.caption).foregroundStyle(.secondary)
          }
        }.disabled(item.state == .accepted || work != nil)
      }
    }
  }

  private func loadSources() async {
    guard let workspace = model.workspace else { return }
    automatic = model.automaticKnowledgeSuggestions
    do {
      let available = try await workspace.knowledgeSuggestionSources(documentID: documentID)
      try Task.checkCancellation()
      guard model.workspace === workspace, available.allSatisfy({ $0.documentRevision == revision }) else {
        throw WikiError.changedSource
      }
      sources = available
      if available.isEmpty {
        selected = nil
        review = nil
        message = "이 문서에는 분석할 원문이 없습니다."
      } else if available.contains(where: { $0.id == selected }) {
        reviewReloadID = UUID()
      } else {
        selected = available.first?.id
      }
    } catch is CancellationError {}
    catch { message = error.localizedDescription; review = nil }
  }

  private func loadSelectedSource() async {
    guard let workspace = model.workspace, let source = sources.first(where: { $0.id == selected }) else { return }
    do {
      let value = try await workspace.knowledgeSuggestionReview(for: source)
      guard !Task.isCancelled, model.workspace === workspace, selected == source.id else { return }
      review = value; message = nil
    } catch {
      guard !Task.isCancelled, model.workspace === workspace, selected == source.id else { return }
      review = nil; message = error.localizedDescription
    }
  }

  private func generate(_ source: WikiKnowledgeSource) {
    guard let workspace = model.workspace, let provider = model.knowledgeSuggestionProvider,
      selected == source.id, work == nil else { return }
    message = nil
    generationError = nil
    work = Task {
      defer { work = nil }
      do {
        let value = try await workspace.generateKnowledgeSuggestions(for: source, provider: provider)
        if !Task.isCancelled, model.workspace === workspace, selected == source.id { review = value }
      } catch {
        guard model.workspace === workspace, selected == source.id else { return }
        if !Task.isCancelled && !(error is CancellationError) { generationError = error.localizedDescription }
        reviewReloadID = UUID()
      }
    }
  }
}

private struct FolioKnowledgeSuggestionReviewView: View {
  let model: WikiAppModel
  let source: WikiKnowledgeSource
  let suggestion: WikiKnowledgeSuggestion
  let candidates: [WikiKnowledgeSuggestion]
  let updated: (WikiKnowledgeSuggestionReview) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var preview: FolioKnowledgeSourceSelection?
  @State private var name = ""
  @State private var kind = WikiKnowledgeNodeKind.concept
  @State private var domain = ""
  @State private var alias = false
  @State private var choices: [WikiKnowledgeGraphNode] = []
  @State private var selectedConcept: String?
  @State private var query = ""
  @State private var cursor: String?
  @State private var predicates: [WikiKnowledgePredicateDefinition] = []
  @State private var selectedPredicate: String?
  @State private var newPredicateID: String?
  @State private var endpoints: [WikiKnowledgeConceptRecord] = []
  @State private var reversed = false
  @State private var polarity = WikiKnowledgeAssertion.Polarity.unspecified
  @State private var conditions: [String] = []
  @State private var message: String?
  @State private var saving = false

  var body: some View {
    NavigationStack {
      Form {
        Section("원문 근거") {
          Text(suggestion.evidence.text).textSelection(.enabled)
          Button(suggestion.evidence.displayLocation, systemImage: "doc.text.magnifyingglass") { openSource() }
        }
        if suggestion.concept != nil { conceptEditor }
        if let relation = suggestion.relation { relationEditor(relation) }
        if let message { Text(message).foregroundStyle(.secondary) }
        Button("제외", role: .destructive) { save(.reject) }.disabled(saving)
      }
      .navigationTitle("제안 검토")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() }.disabled(saving) } }
      .interactiveDismissDisabled(saving)
      .sheet(item: $preview) { FolioKnowledgeSourceView(selection: $0) }
      .task(id: query) { if suggestion.concept != nil { await loadChoices(more: false) } }
      .task {
        guard let workspace = model.workspace else { return }
        name = suggestion.concept?.name ?? ""
        kind = suggestedKind
        query = name
        if let relation = suggestion.relation {
          polarity = relation.polarity
          conditions = relation.conditions
          do {
            let profile = try await workspace.readKnowledgeProfile().profile ?? .personal
            if let first = candidates.first(where: { $0.id == relation.subject })?.recordID,
              let second = candidates.first(where: { $0.id == relation.object })?.recordID {
              guard first != second else { throw WikiError.invalidSource("관계 양쪽이 같은 개념에 연결됐습니다.") }
              let a = try await workspace.readKnowledgeConcept(id: first)
              let b = try await workspace.readKnowledgeConcept(id: second)
              guard !Task.isCancelled, model.workspace === workspace else { return }
              endpoints = [a, b]
            }
            guard !Task.isCancelled, model.workspace === workspace else { return }
            predicates = profile.predicates
            if !predicates.contains(where: { $0.id == relation.predicate.id }) {
              predicates.append(relation.predicate)
              newPredicateID = relation.predicate.id
            }
            selectedPredicate = relation.predicate.id
          } catch { message = error.localizedDescription }
        }
      }
    }
    .folioSheetSize(width: 590, height: 650)
  }

  @ViewBuilder private var conceptEditor: some View {
    Section("기존 개념에 연결") {
      TextField("이름·별칭 검색", text: $query)
      Picker("개념", selection: $selectedConcept) {
        Text("선택").tag(String?.none)
        ForEach(choices) { node in Text(conceptLabel(node)).tag(Optional(node.id)) }
      }
      if cursor != nil { Button("다른 개념 더 보기") { Task { await loadChoices(more: true) } } }
      Toggle("이 표현을 별칭에도 추가", isOn: $alias)
      Button("선택한 개념에 연결") {
        guard let node = choices.first(where: { $0.id == selectedConcept }) else { return }
        save(.linkConcept(id: node.reference.recordID, revision: node.revision, addAlias: alias))
      }.disabled(selectedConcept == nil || saving)
    }
    Section("새 개념") {
      TextField("이름", text: $name)
      TextField("분야", text: $domain)
      Picker("종류", selection: $kind) {
        ForEach(WikiKnowledgeNodeKind.allCases, id: \.self) { Text(folioKnowledgeKindName($0)).tag($0) }
      }
      Button("새 개념으로 저장") { save(.createConcept(name: name, kind: kind, domain: domain)) }
        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
    }
  }

  private func relationEditor(_ relation: WikiKnowledgeSuggestion.Relation) -> some View {
    Section("관계") {
      let from = candidates.first { $0.id == relation.subject }
      let to = candidates.first { $0.id == relation.object }
      let names = endpoints.count == 2 ? endpoints.map { folioKnowledgeConceptName($0.concept) }
        : [from?.concept?.name ?? "", to?.concept?.name ?? ""]
      LabeledContent("출발", value: names[reversed ? 1 : 0])
      LabeledContent("도착", value: names[reversed ? 0 : 1])
      Toggle("방향 바꾸기", isOn: $reversed).disabled(endpoints.count != 2)
      Picker("관계", selection: $selectedPredicate) {
        ForEach(predicates) { predicate in
          Text(predicate.label + (predicate.id == newPredicateID ? " · 새 관계" : "")).tag(Optional(predicate.id))
        }
      }
      if let value = predicates.first(where: { $0.id == selectedPredicate }) {
        Text(value.definition)
        if value.id == newPredicateID { Text("채택할 때 이 관계 정의도 저장합니다.").foregroundStyle(.secondary) }
        if endpoints.count == 2 && !allowsEndpoints(value) {
          Text("이 관계의 양쪽 개념 종류를 확인하거나 다른 관계를 고르세요.").foregroundStyle(.secondary)
        }
      }
      Picker("극성", selection: $polarity) {
        Text("긍정").tag(WikiKnowledgeAssertion.Polarity.affirmed)
        Text("부정").tag(WikiKnowledgeAssertion.Polarity.negated)
        Text("명시되지 않음").tag(WikiKnowledgeAssertion.Polarity.unspecified)
      }
      ForEach(conditions.indices, id: \.self) { index in
        HStack {
          TextField("원문의 조건 문구", text: $conditions[index])
          Button("조건 제거", systemImage: "minus.circle") { conditions.remove(at: index) }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
      }
      Button("원문 조건 추가", systemImage: "plus") { conditions.append("") }.disabled(conditions.count >= 8)
      if from?.recordID == nil || to?.recordID == nil {
        Text("양쪽 개념을 먼저 연결하거나 저장하세요.").foregroundStyle(.secondary)
      }
      Button("근거와 함께 관계 채택", action: acceptRelation)
        .disabled(saving || !canAcceptRelation)
    }
  }

  private var canAcceptRelation: Bool {
    guard let selected = predicates.first(where: { $0.id == selectedPredicate }) else { return false }
    return allowsEndpoints(selected)
  }

  private func acceptRelation() {
    guard let predicate = predicates.first(where: { $0.id == selectedPredicate }), allowsEndpoints(predicate) else { return }
    let revisions = Dictionary(uniqueKeysWithValues: endpoints.map { ($0.concept.id, $0.revision) })
    let reviewed = conditions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    save(.acceptRelation(predicate: predicate, endpointRevisions: revisions, reversed: reversed,
      polarity: polarity, conditions: reviewed))
  }

  private var suggestedKind: WikiKnowledgeNodeKind {
    let related = candidates.compactMap { $0.state == .rejected ? nil : $0.relation }
    let preferred = suggestion.concept?.kind ?? .concept
    let kinds = WikiKnowledgeNodeKind.allCases.filter { kind in
      related.allSatisfy { relation in
        if relation.subject == suggestion.id { return relation.predicate.subjectKinds.contains(.init(kind)) }
        if relation.object == suggestion.id { return relation.predicate.objectKinds.contains(.init(kind)) }
        return true
      }
    }
    return kinds.count == 1 ? kinds[0] : preferred
  }

  private func allowsEndpoints(_ predicate: WikiKnowledgePredicateDefinition) -> Bool {
    guard endpoints.count == 2 else { return false }
    let subject = endpoints[reversed ? 1 : 0].concept.effectiveNodeKind
    let object = endpoints[reversed ? 0 : 1].concept.effectiveNodeKind
    return predicate.allows(subject: .init(subject), object: .init(object))
  }

  private func conceptLabel(_ node: WikiKnowledgeGraphNode) -> String {
    guard case .concept(let record) = node.record else { return node.title }
    return [node.title, record.concept.domain, folioKnowledgeKindName(record.concept.effectiveNodeKind)]
      .filter { !$0.isEmpty }.joined(separator: " · ")
  }

  private func loadChoices(more: Bool) async {
    guard let workspace = model.workspace else { return }
    let search = query
    if !more { choices = []; selectedConcept = nil; cursor = nil }
    do {
      let page = try await workspace.knowledgeGraphNodes(query: search.isEmpty ? nil : search,
        recordKinds: [.concept], cursor: more ? cursor : nil, limit: 20)
      guard !Task.isCancelled, model.workspace === workspace, search == query else { return }
      choices += page.nodes.filter { $0.state == "accepted" }
      cursor = page.nextCursor
      if !page.diagnostics.isEmpty { message = "일부 개념을 확인하지 못했습니다." }
    } catch is CancellationError {}
    catch { if search == query { message = error.localizedDescription } }
  }

  private func openSource() {
    guard let workspace = model.workspace else { return }
    Task {
      do {
        let value = try await FolioKnowledgeSourceSelection.load(suggestion.evidence, in: workspace)
        if model.workspace === workspace { preview = value }
      } catch { message = error.localizedDescription }
    }
  }

  private func save(_ decision: WikiKnowledgeSuggestionDecision) {
    guard let workspace = model.workspace, !saving else { return }
    saving = true; message = nil
    Task {
      defer { saving = false }
      do {
        let result = try await workspace.reviewKnowledgeSuggestion(suggestion.id, source: source, decision: decision)
        if model.workspace === workspace { updated(result) }
      } catch { message = error.localizedDescription }
    }
  }
}

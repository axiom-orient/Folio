import FolioOntology
import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import SwiftUI
import UniformTypeIdentifiers

/// Persisted by the application's existing, workspace-scoped draft repository.
struct FolioKnowledgeDraft: Codable, Equatable, Identifiable {
  enum Kind: String, Codable { case concept, thought, relation }
  var id = UUID().uuidString.lowercased()
  var kind: Kind
  var name = ""
  var aliases = ""
  var domain = ""
  var definition = ""
  var nodeKind: ConceptKind = .concept
  var statement = ""
  var condition = ""
  var polarity: AssertionPolarity?
  var evidence: [WikiKnowledgeEvidence] = []
  var subject: RecordReference?
  var predicateID = ""
  var target: RecordReference?
  var expectedRevisions: [String: String] = [:]
  var schemaRevision: String?
  var customPredicateID = "urn:folio:predicate:" + UUID().uuidString.lowercased()
  var customPredicateName = ""
  var customPredicateDefinition = ""
}

struct FolioKnowledgeHomeView: View {
  let model: WikiAppModel
  @Bindable var window: WikiWindowState
  let openLibrary: () -> Void
  @Environment(\.folioAppConnectionAction) private var appConnection
  @State private var inventory: WikiKnowledgeGraphInventory?
  @State private var nodes: [WikiKnowledgeGraphNode] = []
  @State private var nextCursor: String?
  @State private var pageDiagnostics: [String] = []
  @State private var pageLoaded = false
  @State private var loadingMore = false
  @State private var pageTask: Task<Void, Never>?
  @State private var graphLoadID: GraphLoadID?
  @State private var loading = false
  @State private var message: String?
  private var filter: Filter { window.knowledgeFilter }
  @State private var editor: Editor?
  @State private var exportDocument: FolioKnowledgeJSONDocument?
  @State private var showingExport = false
  @State private var showingMap = false
  @State private var reviewingLibrary = false
  @State private var preparingExport = false
  @State private var exportTask: Task<Void, Never>?
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var sizeClass
  #endif

  private typealias Filter = WikiWindowState.KnowledgeFilter
  private enum Editor: String, Identifiable {
    case concept, thought
    var id: Self { self }
  }
  private struct LoadID: Hashable {
    let admitted: Bool
    let generation: Int
    let refresh: UUID
    let revision: String?
    let query: String
    let filter: Filter
  }
  private struct GraphLoadID: Hashable {
    let admitted: Bool
    let generation: Int
    let refresh: UUID
    let revision: String?
  }
  private var loadID: LoadID {
    .init(admitted: model.hasOpenWorkspace, generation: model.workspaceGeneration,
      refresh: window.knowledgeRefreshID, revision: model.snapshot?.revision,
      query: window.knowledgeQuery.trimmingCharacters(in: .whitespacesAndNewlines), filter: filter)
  }
  private var isCompact: Bool {
    #if os(iOS)
    sizeClass == .compact
    #else
    false
    #endif
  }

  var body: some View {
    Group {
      if !model.hasOpenWorkspace { FolioWelcomeView(openLibrary: openLibrary) }
      else if isCompact {
        NavigationStack(path: $window.knowledgePath) {
          listing.navigationDestination(for: WikiWindowState.KnowledgeRoute.self, destination: detail)
        }
      } else {
        NavigationSplitView {
          listing.navigationSplitViewColumnWidth(min: 250, ideal: 300, max: 380)
        } detail: {
          NavigationStack(path: linkedKnowledge) {
            Group {
              if let route = window.knowledgePath.first { detail(route) }
              else { ContentUnavailableView("지식을 선택하세요", systemImage: "lightbulb") }
            }.navigationDestination(for: WikiWindowState.KnowledgeRoute.self, destination: detail)
          }
        }
      }
    }
    .sheet(isPresented: $reviewingLibrary) { FolioLibrarySuggestionsView(model: model, window: window) }
    .sheet(isPresented: $showingMap) { FolioKnowledgeMapView(model: model, window: window) }
    .task(id: loadID) { await load(loadID) }
    .sheet(item: $editor) { selection in
      FolioPersonalKnowledgeView(model: model, kind: selection == .concept ? .concept : .thought) { route in
        window.knowledgePath = [route]; window.knowledgeRefreshID = UUID()
      }
    }
    .onChange(of: model.workspaceGeneration) { _, _ in
      inventory = nil; nodes = []; nextCursor = nil; pageLoaded = false; editor = nil
      exportTask?.cancel(); pageTask?.cancel(); showingExport = false; exportDocument = nil
    }
    .onChange(of: window.knowledgeCreationRequest) { _, _ in editor = .concept }
    .fileExporter(isPresented: $showingExport, document: exportDocument, contentType: .json,
      defaultFilename: "Folio-지식") { result in
      if case .failure(let error) = result { message = error.localizedDescription }
      exportDocument = nil
    }
    .onDisappear { exportTask?.cancel(); pageTask?.cancel() }
  }

  private var linkedKnowledge: Binding<[WikiWindowState.KnowledgeRoute]> {
    Binding(get: { Array(window.knowledgePath.dropFirst()) }, set: { links in
      window.knowledgePath = window.knowledgePath.first.map { [$0] + links } ?? []
    })
  }
  private var listing: some View {
    List {
      if loading { ProgressView("지식 불러오는 중…") }
      if preparingExport { ProgressView("내보낼 지식 준비 중…") }
      if let message {
        Section {
          Text(message).font(.callout).foregroundStyle(.secondary)
          Button("다시 불러오기") { window.knowledgeRefreshID = UUID() }
        }
      }
      if !pageDiagnostics.isEmpty {
        DisclosureGroup("일부 기록을 확인하지 못했습니다") {
          ForEach(Array(pageDiagnostics.enumerated()), id: \.offset) { Text($0.element).font(.caption) }
        }.foregroundStyle(.secondary)
      }
      if pageLoaded {
        if !conceptNodes.isEmpty {
          Section("개념") {
            ForEach(conceptNodes) { node in
              routeRow(.concept(node.reference.recordID)) {
                VStack(alignment: .leading, spacing: 4) {
                  Text(node.title).font(.body)
                  if case .concept(let record) = node.record {
                    Text(conceptSubtitle(record.concept)).font(.caption).foregroundStyle(.secondary)
                  }
                }.padding(.vertical, 4)
              }
            }
          }
        }
        if !assertionNodes.isEmpty {
          Section("주장·연결") {
            ForEach(assertionNodes) { node in
              routeRow(.assertion(node.reference.recordID)) {
                if case .assertion(let record) = node.record {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: folioKnowledgeStatement(record.assertion)).lineLimit(3)
                    let origin = folioKnowledgeOrigin(record.assertion.provenance, hasEvidence: !record.assertion.evidence.isEmpty)
                    Text([reviewState(node).label, origin].compactMap { $0 }.joined(separator: " · "))
                      .font(.caption).foregroundStyle(.secondary)
                  }.padding(.vertical, 4)
                }
              }
            }
          }
        }
        if conceptNodes.isEmpty && assertionNodes.isEmpty && !loading && nextCursor == nil {
          Section {
            ContentUnavailableView(window.knowledgeQuery.isEmpty ? "개념을 추가해 보세요" : "일치하는 지식이 없습니다",
              systemImage: window.knowledgeQuery.isEmpty ? "lightbulb" : "magnifyingglass")
            if window.knowledgeQuery.isEmpty && filter == .all {
              Button("개념 추가", systemImage: "plus") { editor = .concept }
                .accessibilityIdentifier("knowledge-create-concept")
            }
          }
        }
        if nextCursor != nil {
          Button(action: loadMore) {
            if loadingMore { ProgressView() } else { Text("더 보기") }
          }.disabled(loadingMore).frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("knowledge-load-more")
        }
      }
    }
    .navigationTitle("지식")
    .searchable(text: $window.knowledgeQuery, prompt: "이름·내용으로 찾기")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        if !isEmptyKnowledge {
          Button("개념 추가", systemImage: "plus") { editor = .concept }
            .accessibilityIdentifier("knowledge-add")
        }
      }
      ToolbarItem(placement: .secondaryAction) {
        Menu("더 보기", systemImage: "ellipsis") {
          Button("내 생각 쓰기", systemImage: "pencil") { editor = .thought }
          Button("자료에서 연결", systemImage: "doc.text.magnifyingglass") { model.openKnowledgeSearch(in: window) }
          Button("자료함 지식 제안", systemImage: "sparkles") { reviewingLibrary = true }
          Button("개인 지식 지도", systemImage: "point.3.connected.trianglepath.dotted") { showingMap = true }
            .accessibilityIdentifier("knowledge-map-open")
          Picker("보기", selection: $window.knowledgeFilter) { ForEach(Filter.allCases) { Text($0.rawValue).tag($0) } }
          Button("자료함 선택", systemImage: "books.vertical", action: openLibrary)
          #if os(iOS)
          if model.hasOpenWorkspace, let connect = appConnection {
            Button("앱 연결", systemImage: "app.connected.to.app.below.fill", action: connect)
          }
          #endif
          Button("지식 내보내기", systemImage: "square.and.arrow.up", action: export)
            .disabled(preparingExport)
        }.accessibilityIdentifier("knowledge-options")
      }
    }
    .refreshable { window.knowledgeRefreshID = UUID() }
  }
  @ViewBuilder private func routeRow<Content: View>(_ route: WikiWindowState.KnowledgeRoute,
    @ViewBuilder content: () -> Content) -> some View {
    if isCompact { NavigationLink(value: route, label: content) }
    else {
      Button { window.knowledgePath = [route] } label: { content().frame(maxWidth: .infinity, alignment: .leading) }
        .buttonStyle(.plain).listRowBackground(window.knowledgePath.first == route ? Color.accentColor.opacity(0.12) : Color.clear)
        .accessibilityAddTraits(window.knowledgePath.first == route ? .isSelected : [])
    }
  }
  @ViewBuilder private func detail(_ route: WikiWindowState.KnowledgeRoute) -> some View {
    FolioKnowledgeDetailView(model: model, window: window, navigationPath: $window.knowledgePath,
      inventory: inventory, route: route,
      initialNode: nodes.first { $0.reference == route.reference }).id(route)
  }
  private var conceptNodes: [WikiKnowledgeGraphNode] { nodes.filter { $0.state == "accepted" && $0.reference.kind == .concept && filter != .assertion } }
  private var assertionNodes: [WikiKnowledgeGraphNode] { nodes.filter { $0.state == "accepted" && $0.reference.kind == .assertion && (filter == .all || filter == .assertion) } }
  private func reviewState(_ node: WikiKnowledgeGraphNode) -> WikiAssertionReviewState {
    guard let inventory, graphLoadID?.revision == model.snapshot?.revision,
      inventory.assertions.contains(where: { $0.assertion.id == node.reference.recordID && $0.revision == node.revision })
    else { return .unchecked }
    return inventory.reviewState(for: node.reference.recordID)
  }
  private var isEmptyKnowledge: Bool {
    pageLoaded && !loading && conceptNodes.isEmpty && assertionNodes.isEmpty && nextCursor == nil
      && window.knowledgeQuery.isEmpty && filter == .all
  }
  private func nodeKinds(for filter: Filter) -> Set<ConceptKind> {
    switch filter { case .concept: [.concept]; case .classification: [.class]; case .individual: [.individual]; default: [] }
  }
  private func recordKinds(for filter: Filter) -> Set<RecordReference.Kind> {
    switch filter { case .all: []; case .assertion: [.assertion]; default: [.concept] }
  }
  private func conceptSubtitle(_ concept: WikiKnowledgeConcept) -> String {
    ([concept.domain, concept.effectiveNodeKind == .concept ? "" : folioKnowledgeKindName(concept.effectiveNodeKind),
      folioKnowledgeOrigin(concept.provenance, hasEvidence: !concept.mentions.isEmpty)]).filter { !$0.isEmpty }.joined(separator: " · ")
  }
  private func load(_ submitted: LoadID) async {
    guard submitted.admitted, model.hasOpenWorkspace, let workspace = model.workspace else {
      inventory = nil; graphLoadID = nil; nodes = []; nextCursor = nil
      pageDiagnostics = []; pageLoaded = false; loading = false
      return
    }
    loading = true; loadingMore = false; message = nil; pageTask?.cancel()
    do {
      if !submitted.query.isEmpty { try await Task.sleep(for: .milliseconds(180)) }
      let page = try await workspace.knowledgeGraphNodes(query: submitted.query.isEmpty ? nil : submitted.query,
        nodeKinds: nodeKinds(for: submitted.filter), recordKinds: recordKinds(for: submitted.filter),
        documentID: nil, includePersonal: true, limit: 50)
      guard !Task.isCancelled, submitted == loadID else { return }
      nodes = page.nodes; nextCursor = page.nextCursor; pageDiagnostics = page.diagnostics; pageLoaded = true; loading = false
      let graphID = GraphLoadID(admitted: submitted.admitted, generation: submitted.generation,
        refresh: submitted.refresh, revision: submitted.revision)
      if graphLoadID != graphID {
        inventory = nil
        let result = try await workspace.knowledgeGraphInventory(documentID: nil, includePersonal: true)
        guard !Task.isCancelled, submitted == loadID else { return }
        inventory = result; graphLoadID = graphID
      }
    } catch is CancellationError { }
    catch { if submitted == loadID && !Task.isCancelled { loading = false; message = error.localizedDescription } }
  }
  private func loadMore() {
    guard !loadingMore, let cursor = nextCursor, let workspace = model.workspace else { return }
    let submitted = loadID
    loadingMore = true
    pageTask = Task { @MainActor in
      defer { if submitted == loadID { loadingMore = false }; pageTask = nil }
      do {
        let page = try await workspace.knowledgeGraphNodes(query: submitted.query.isEmpty ? nil : submitted.query,
          nodeKinds: nodeKinds(for: submitted.filter), recordKinds: recordKinds(for: submitted.filter),
          documentID: nil, includePersonal: true, cursor: cursor, limit: 50)
        guard !Task.isCancelled, submitted == loadID else { return }
        let known = Set(nodes.map(\.id)); nodes += page.nodes.filter { !known.contains($0.id) }
        nextCursor = page.nextCursor; pageDiagnostics += page.diagnostics
      } catch is CancellationError { }
      catch { if submitted == loadID { message = "목록이 바뀌었습니다. 다시 불러와 주세요. " + error.localizedDescription } }
    }
  }
  private func export() {
    guard !preparingExport, let workspace = model.workspace else { return }
    let generation = model.workspaceGeneration
    preparingExport = true
    exportTask = Task { @MainActor in
      defer { preparingExport = false; exportTask = nil }
      do {
        let result = try await workspace.exportKnowledgeGraphJSONLD(documentID: nil, includePersonal: true)
        guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
        if !result.complete { message = "일부 범위만 내보냈습니다. 파일에 기록한 확인 한계를 함께 확인해 주세요." }
        exportDocument = FolioKnowledgeJSONDocument(data: result.data); showingExport = true
      } catch is CancellationError { }
      catch { if generation == model.workspaceGeneration { message = error.localizedDescription } }
    }
  }
}

private struct FolioKnowledgeJSONDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  let data: Data
  init(data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
    self.data = data
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct FolioPersonalKnowledgeView: View {
  let model: WikiAppModel
  let kind: FolioKnowledgeDraft.Kind
  var conceptID: String? = nil
  let reviewedConcept: WikiKnowledgeConceptRecord?
  var existingConcept: WikiKnowledgeConceptRecord? = nil
  var existingAssertion: WikiKnowledgeAssertionRecord? = nil
  let onSaved: (WikiWindowState.KnowledgeRoute) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var draft: FolioKnowledgeDraft
  @State private var loaded = false
  @State private var saving = false
  @State private var completed = false
  @State private var message: String?
  @State private var task: Task<Void, Never>?
  private let generation: Int

  init(model: WikiAppModel, kind: FolioKnowledgeDraft.Kind, conceptID: String? = nil,
    initialNodeKind: ConceptKind = .concept, reviewedConcept: WikiKnowledgeConceptRecord? = nil,
    existingConcept: WikiKnowledgeConceptRecord? = nil, existingAssertion: WikiKnowledgeAssertionRecord? = nil,
    onSaved: @escaping (WikiWindowState.KnowledgeRoute) -> Void) {
    self.model = model; self.kind = kind; self.conceptID = reviewedConcept?.concept.id ?? conceptID; self.onSaved = onSaved
    self.reviewedConcept = reviewedConcept
    self.existingConcept = existingConcept; self.existingAssertion = existingAssertion
    generation = model.workspaceGeneration
    var initial = FolioKnowledgeDraft(kind: kind)
    initial.nodeKind = initialNodeKind
    if let record = existingConcept {
      initial.id = record.concept.id; initial.name = folioKnowledgeConceptName(record.concept)
      initial.aliases = (record.concept.labels.first?.aliases ?? []).joined(separator: ", ")
      initial.domain = record.concept.domain; initial.definition = record.concept.definition?.text ?? ""
      initial.nodeKind = record.concept.effectiveNodeKind; initial.expectedRevisions[record.concept.id] = record.revision
    }
    if let record = existingAssertion {
      initial.id = record.assertion.id; initial.statement = record.assertion.statement.text
      initial.expectedRevisions[record.assertion.id] = record.revision
    }
    _draft = State(initialValue: initial)
  }
  private var key: String {
    if let existingConcept { return "concept:" + existingConcept.concept.id }
    if let existingAssertion { return "thought:edit:" + existingAssertion.assertion.id }
    return kind == .concept ? "concept:new" : "thought:" + (conceptID ?? "new")
  }
  var body: some View {
    NavigationStack {
      Form {
        if loaded {
          if kind == .concept {
            TextField("개념 이름", text: $draft.name).accessibilityIdentifier("personal-concept-name")
            TextField("짧은 정의 · 선택", text: $draft.definition, axis: .vertical).lineLimit(2...5)
            DisclosureGroup("다른 이름·종류") {
              TextField("다른 이름 · 쉼표로 구분", text: $draft.aliases)
              TextField("분야 · 선택", text: $draft.domain)
              if let existingConcept {
                LabeledContent("종류", value: folioKnowledgeKindName(existingConcept.concept.effectiveNodeKind))
              } else {
                Picker("종류", selection: $draft.nodeKind) {
                  ForEach(ConceptKind.allCases, id: \.self) { Text(folioKnowledgeKindName($0)).tag($0) }
                }
              }
            }
          } else {
            if let reviewedConcept {
              Label(folioKnowledgeConceptName(reviewedConcept.concept), systemImage: "lightbulb")
            }
            TextField("내 생각", text: $draft.statement, axis: .vertical).lineLimit(5...12)
              .accessibilityIdentifier("personal-thought-statement")
          }
          Label(folioKnowledgeOrigin(existingConcept?.concept.provenance ?? existingAssertion?.assertion.provenance
            ?? .init(origin: .userAuthored), hasEvidence: existingConcept?.concept.mentions.isEmpty == false
              || existingAssertion?.assertion.evidence.isEmpty == false), systemImage: "pencil")
            .font(.caption).foregroundStyle(.secondary)
        }
        if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
        if saving { ProgressView("저장 중…") }
      }
      .disabled(saving)
      .navigationTitle(existingConcept != nil || existingAssertion != nil ? "수정" : (kind == .concept ? "개념 추가" : "내 생각 쓰기"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() }.disabled(saving) }
        ToolbarItem(placement: .confirmationAction) {
          Button("저장", action: save).disabled(!loaded || saving || (kind == .concept ? draft.name : draft.statement)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("personal-knowledge-save")
        }
      }
      .interactiveDismissDisabled(saving)
      .task {
        guard !loaded else { return }
        do {
          if let saved = try model.knowledgeDraft(for: key) { draft = saved }
          if let existingConcept { draft.nodeKind = existingConcept.concept.effectiveNodeKind }
          loaded = true
        }
        catch { message = error.localizedDescription }
      }
      .onChange(of: draft) { _, _ in persist() }
      .onChange(of: model.workspaceGeneration) { _, _ in task?.cancel(); dismiss() }
      .onDisappear { persist(); task?.cancel() }
    }.folioSheetSize(width: 520, height: 420)
  }
  private func persist() {
    guard loaded, !completed, generation == model.workspaceGeneration else { return }
    do { try model.storeKnowledgeDraft(draft, for: key) }
    catch { message = error.localizedDescription }
  }
  private func save() {
    guard !saving, generation == model.workspaceGeneration else { return }
    persist(); saving = true; message = nil
    let submitted = draft
    task = Task { @MainActor in
      defer { saving = false; task = nil }
      let saved: Bool
      if kind == .concept {
        saved = await model.savePersonalKnowledgeConcept(id: submitted.id, name: submitted.name,
          aliases: submitted.aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) },
          domain: submitted.domain, definition: submitted.definition, nodeKind: submitted.nodeKind,
          expectedRevision: submitted.expectedRevisions[submitted.id])
      } else {
        saved = await model.savePersonalKnowledgeAssertion(id: submitted.id, statement: submitted.statement,
          conceptIDs: existingAssertion?.assertion.conceptIDs ?? conceptID.map { [$0] } ?? [],
          expectedRevision: submitted.expectedRevisions[submitted.id],
          expectedConceptRevisions: reviewedConcept.map { [$0.concept.id: $0.revision] })
      }
      guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
      if saved {
        completed = true
        do { try model.removeKnowledgeDraft(for: key) }
        catch { model.message = error.localizedDescription }
        onSaved(kind == .concept ? .concept(submitted.id) : .assertion(submitted.id)); dismiss()
      } else { message = model.message ?? "저장하지 못했습니다." }
    }
  }
}

extension WikiAssertionReviewState {
  var label: String? {
    switch self {
    case .verified: "원문 대조 완료"
    case .unquoted: nil
    case .superseded: "이전 판단"
    case .forked: "정정안 충돌"
    case .disputed: "판단 상충"
    case .changed: "원문·연결 재확인 필요"
    case .inaccessible: "원문·연결을 열 수 없음"
    case .unchecked: "확인 전"
    case .inactive: "비활성 기록"
    }
  }
}

func folioKnowledgeConceptName(_ concept: WikiKnowledgeConcept) -> String { concept.labels.first?.preferred ?? "이름 없음" }
func folioKnowledgeKindName(_ kind: ConceptKind) -> String {
  switch kind { case .concept: "개념"; case .class: "분류"; case .individual: "개별 대상" }
}
func folioKnowledgePredicateHelp(_ predicate: PredicateDefinition) -> String {
  guard let standard = OntologyProfile.personal.predicate(id: predicate.id),
    standard == predicate else { return predicate.definition }
  switch predicate.id {
  case "urn:folio:predicate:broader": return "더 넓은 개념을 연결합니다."
  case "urn:folio:predicate:related": return "두 개념을 서로 연결합니다."
  case "urn:folio:predicate:subclassOf": return "더 넓은 분류를 연결합니다."
  case "urn:folio:predicate:instanceOf": return "이 대상이 속하는 분류를 연결합니다."
  case "urn:folio:predicate:supports": return "지지하는 주장을 연결합니다."
  case "urn:folio:predicate:challenges": return "문제를 제기하는 주장을 연결합니다."
  default: return predicate.definition
  }
}
func folioKnowledgeOrigin(_ provenance: KnowledgeProvenance?, hasEvidence: Bool) -> String {
  switch provenance?.origin {
  case .userAuthored: "직접 작성" + (hasEvidence ? " · 자료 연결" : " · 외부 인용 없음")
  case .modelProposal: "모델 제안에서 시작" + (hasEvidence ? " · 자료 연결" : " · 외부 인용 없음")
  case .automation: (provenance?.providerID == "folio.cli" ? "Mac CLI에서 작성" : "자동화로 작성")
    + (hasEvidence ? " · 자료 연결" : " · 외부 인용 없음")
  case .sourceSelection: "자료에서 연결"
  default: hasEvidence ? "자료 연결" : "외부 인용 없음"
  }
}
func folioKnowledgeName(_ reference: RecordReference, in inventory: WikiKnowledgeGraphInventory) -> String {
  switch reference.kind {
  case .concept: inventory.concepts.first { $0.concept.id == reference.recordID }.map { folioKnowledgeConceptName($0.concept) } ?? "찾을 수 없는 개념"
  case .assertion: inventory.assertions.first { $0.assertion.id == reference.recordID }?.assertion.statement.text ?? "찾을 수 없는 주장"
  }
}
func folioKnowledgeStatement(_ assertion: WikiKnowledgeAssertion, wording: String? = nil) -> String {
  let prefix: String
  switch assertion.polarity {
  case .negated: prefix = "부정 · "
  case .unspecified:
    if case .binary = assertion.form { prefix = "미정 · " } else { prefix = "" }
  default: prefix = ""
  }
  return prefix + (wording ?? assertion.statement.text)
}

func folioKnowledgeAssertionTitle(_ assertion: WikiKnowledgeAssertion, in inventory: WikiKnowledgeGraphInventory) -> String {
  guard case .binary(let subject, let predicateID, let object) = assertion.form, case .node(let target) = object else {
    return folioKnowledgeStatement(assertion)
  }
  let predicate = inventory.predicates.first { $0.id == predicateID }?.label ?? "관계"
  return folioKnowledgeStatement(assertion, wording:
    folioKnowledgeName(subject, in: inventory) + " → " + predicate + " → " + folioKnowledgeName(target, in: inventory))
}

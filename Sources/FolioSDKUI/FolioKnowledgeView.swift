import FolioCore
import SwiftUI
import UniformTypeIdentifiers

/// Optional, read-only knowledge UI. Embed it in the host's NavigationStack.
/// The host owns session lifetime and uses its prepare/execute/status APIs for edits.
@MainActor
public struct FolioKnowledgeView: View {
  private let session: FolioSession
  private let documentID: String?
  private let includePersonal: Bool
  @State private var query = ""
  @State private var nodes: [FolioKnowledgeGraphNode] = []
  @State private var cursor: String?
  @State private var diagnostics: [String] = []
  @State private var complete = true
  @State private var loading = false
  @State private var generation = UUID()
  @State private var message: String?
  @State private var exportDocument: KnowledgeExportDocument?
  @State private var showingExporter = false

  public init(session: FolioSession, documentID: String? = nil, includePersonal: Bool = true) {
    self.session = session; self.documentID = documentID; self.includePersonal = includePersonal
  }

  public var body: some View {
    List {
      if nodes.isEmpty && !loading {
        ContentUnavailableView("지식 기록이 없습니다", systemImage: "point.3.connected.trianglepath.dotted",
          description: Text("저장한 개념·분류·대상·주장을 이 범위에서 찾습니다."))
      }
      ForEach(nodes) { node in
        NavigationLink(value: KnowledgeSelection(reference: node.reference, contextID: session.editingContextID)) {
          VStack(alignment: .leading, spacing: 4) {
            Text(node.title)
            Text(nodeSummary(node)).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      if cursor != nil {
        Button("기록 더 보기") { Task { await load(replacing: false) } }
          .accessibilityIdentifier("folio-sdk-knowledge-more")
      }
      if !complete {
        Text("일부 기록은 아직 확인하지 못했습니다.").font(.caption).foregroundStyle(.secondary)
      }
      if !diagnostics.isEmpty {
        DisclosureGroup("확인할 내용") {
          ForEach(diagnostics, id: \.self) { Text($0).font(.caption).textSelection(.enabled) }
        }
      }
    }
    .navigationTitle("내 지식")
    .searchable(text: $query, prompt: "개념·분류·주장 찾기")
    .onSubmit(of: .search) { Task { await load(replacing: true) } }
    .onChange(of: query) { _, _ in cursor = nil }
    .navigationDestination(for: KnowledgeSelection.self) { selection in
      FolioKnowledgeDetail(session: session, selection: selection, documentID: documentID, includePersonal: includePersonal)
    }
    .toolbar {
      ToolbarItem {
        Button("다시 읽기", systemImage: "arrow.clockwise") { Task { await load(replacing: true) } }
      }
      ToolbarItem {
        Button("지식 내보내기", systemImage: "square.and.arrow.up") { Task { await export() } }
          .accessibilityIdentifier("folio-sdk-knowledge-export")
      }
    }
    .disabled(session.isBusy || loading)
    .overlay { if loading { ProgressView() } }
    .task(id: session.editingContextID) { await load(replacing: true) }
    .fileExporter(isPresented: $showingExporter, document: exportDocument, contentType: .json,
      defaultFilename: "Folio-Knowledge") { result in
        if case .failure(let error) = result { message = error.localizedDescription }
      }
    .alert("지식 기록", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
      Button("확인", role: .cancel) { message = nil }
    } message: { Text(message ?? "") }
  }

  private func load(replacing: Bool) async {
    let context = session.editingContextID
    if replacing {
      generation = UUID(); nodes = []; cursor = nil; diagnostics = []; complete = true; loading = false
      message = nil; exportDocument = nil; showingExporter = false
    }
    let request = generation
    let submittedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard session.snapshot != nil, replacing || cursor != nil else { return }
    loading = true
    defer { if request == generation { loading = false } }
    do {
      let page = try await session.knowledgeGraphNodes(query: submittedQuery.isEmpty ? nil : submittedQuery,
        documentID: documentID, includePersonal: includePersonal, cursor: replacing ? nil : cursor)
      guard session.editingContextID == context, generation == request,
        query.trimmingCharacters(in: .whitespacesAndNewlines) == submittedQuery else { return }
      nodes = replacing ? page.nodes : nodes + page.nodes
      cursor = page.nextCursor; diagnostics = page.diagnostics; complete = page.complete
    } catch is CancellationError { }
    catch {
      guard session.editingContextID == context, generation == request else { return }
      cursor = nil; message = error.localizedDescription
    }
  }

  private func export() async {
    let context = session.editingContextID
    do {
      let result = try await session.exportKnowledgeGraphJSONLD(documentID: documentID, includePersonal: includePersonal)
      guard session.editingContextID == context else { return }
      exportDocument = .init(data: result.data); showingExporter = true
      diagnostics = Array(Set(diagnostics + result.diagnostics)).sorted()
      complete = complete && result.complete
    } catch is CancellationError { }
    catch { if session.editingContextID == context { message = error.localizedDescription } }
  }

  private func nodeSummary(_ node: FolioKnowledgeGraphNode) -> String {
    let kind: String
    switch node.nodeKind { case .concept: kind = "개념"; case .class: kind = "분류"; case .individual: kind = "개별 대상"; case nil: kind = "주장" }
    let origin: String
    switch node.provenance?.origin {
    case .userAuthored: origin = "직접 작성"
    case .modelProposal: origin = "모델 제안에서 시작"
    case .automation: origin = node.provenance?.providerID == "folio.cli" ? "Mac CLI에서 작성" : "자동화로 작성"
    default: origin = "저장한 기록"
    }
    return kind + " · " + origin
  }
}

private struct KnowledgeSelection: Hashable {
  let reference: FolioKnowledgeNodeReference
  let contextID: UUID
}

@MainActor
private struct FolioKnowledgeDetail: View {
  let session: FolioSession
  let selection: KnowledgeSelection
  let documentID: String?
  let includePersonal: Bool
  @State private var node: FolioKnowledgeGraphNode?
  @State private var neighborhood: FolioKnowledgeGraphNeighborhood?
  @State private var message: String?
  @State private var quotation: KnowledgeQuotation?
  @State private var visibleConnections = 20
  @State private var visibleDerived = 20

  var body: some View {
    List {
      if let node {
        Section("저장한 기록") {
          Text(node.title).textSelection(.enabled)
          Text(currentness(node.evidenceCurrentness)).font(.caption).foregroundStyle(.secondary)
          if node.provenance?.origin == .userAuthored {
            Text("직접 작성한 이해와 생각입니다.").font(.caption).foregroundStyle(.secondary)
          } else if node.provenance?.origin == .modelProposal {
            Text("모델 제안에서 시작한 기록입니다.").font(.caption).foregroundStyle(.secondary)
          } else if node.provenance?.origin == .automation {
            Text(node.provenance?.providerID == "folio.cli" ? "Mac CLI에서 작성한 기록입니다." : "자동화로 작성한 기록입니다.")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        if !evidence(node).isEmpty {
          Section("연결한 원문") {
            ForEach(evidence(node)) { item in
              Button { Task { await read(item) } } label: {
                VStack(alignment: .leading, spacing: 4) {
                  Text(item.source.title)
                  Text(item.displayLocation).font(.caption).foregroundStyle(.secondary)
                }
              }
            }
          }
        }
      }
      if let neighborhood {
        let connections = neighborhood.inventory.assertions.filter { incident($0.assertion) }
        Section("직접 기록한 관계") {
          ForEach(connections.prefix(visibleConnections), id: \.assertion.id) { row in
            VStack(alignment: .leading, spacing: 4) {
              Text(row.assertion.statement.text).textSelection(.enabled)
              Text(assertionQualifier(row.assertion)).font(.caption).foregroundStyle(.secondary)
              if !row.assertion.conditions.isEmpty {
                DisclosureGroup("기록한 조건") {
                  ForEach(Array(row.assertion.conditions.enumerated()), id: \.offset) { _, field in Text(field.text).font(.caption) }
                }
              }
            }
          }
          if connections.count > visibleConnections {
            Button("더 보기") { visibleConnections += 20 }
          }
        }
        let derived = neighborhood.result.relations.filter { !$0.direct }
        if !derived.isEmpty {
          Section("내 기록에서 계산") {
            ForEach(Array(derived.prefix(visibleDerived).enumerated()), id: \.offset) { _, relation in
              DisclosureGroup {
                ForEach(Array(relation.proof.enumerated()), id: \.offset) { _, step in
                  let saved = neighborhood.inventory.assertions.first { $0.assertion.id == step.assertionID }
                  Text(saved?.assertion.statement.text ?? "전제 기록 확인 필요").font(.caption)
                }
              } label: {
                Text((neighborhood.inventory.predicates.first { $0.id == relation.predicateID }?.label ?? "관계")
                  + " · " + title(relation.object, inventory: neighborhood.inventory))
              }
            }
            if derived.count > visibleDerived {
              Button("더 보기") { visibleDerived += 20 }
            }
          }
        }
        if !neighborhood.complete {
          Text("정해진 범위에서 확인한 연결입니다. 읽지 못한 기록이나 더 깊은 연결이 있을 수 있습니다.")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
      if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
    }
    .navigationTitle(node?.title ?? "지식 기록")
    .disabled(session.isBusy || session.editingContextID != selection.contextID)
    .task(id: session.editingContextID) { await load() }
    .sheet(item: $quotation) { quotation in
      NavigationStack {
        ScrollView { Text(quotation.text).textSelection(.enabled).padding().frame(maxWidth: .infinity, alignment: .leading) }
          .navigationTitle(quotation.title)
          .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { self.quotation = nil } } }
      }
    }
  }

  private func load() async {
    node = nil; neighborhood = nil; quotation = nil; message = nil
    visibleConnections = 20; visibleDerived = 20
    guard session.editingContextID == selection.contextID else { message = "자료함이 바뀌었습니다. 목록으로 돌아가 다시 선택해 주세요."; return }
    do {
      let found = try await session.knowledgeGraphNode(selection.reference, documentID: documentID, includePersonal: includePersonal)
      guard session.editingContextID == selection.contextID else { return }
      node = found
      let links = try await session.knowledgeGraphNeighborhood(node: selection.reference, depth: 2,
        documentID: documentID, includePersonal: includePersonal)
      guard session.editingContextID == selection.contextID else { return }
      neighborhood = links
    } catch is CancellationError { }
    catch { if session.editingContextID == selection.contextID { message = error.localizedDescription } }
  }

  private func read(_ evidence: FolioKnowledgeEvidence) async {
    guard session.editingContextID == selection.contextID else { return }
    do {
      let text = try await session.readKnowledgeEvidence(evidence)
      guard session.editingContextID == selection.contextID else { return }
      quotation = .init(title: evidence.source.title + " · " + evidence.displayLocation, text: text)
    } catch is CancellationError { }
    catch { if session.editingContextID == selection.contextID { message = error.localizedDescription } }
  }

  private func evidence(_ node: FolioKnowledgeGraphNode) -> [FolioKnowledgeEvidence] {
    switch node.record {
    case .concept(let record): record.concept.mentions.map(\.evidence)
    case .assertion(let record): record.assertion.allEvidence
    }
  }
  private func incident(_ assertion: FolioKnowledgeAssertion) -> Bool {
    guard case .binary(let subject, _, let object)? = assertion.form else { return false }
    return subject == selection.reference || object.node == selection.reference
  }
  private func title(_ reference: FolioKnowledgeNodeReference, inventory: FolioKnowledgeGraphInventory) -> String {
    switch reference.kind {
    case .concept: inventory.concepts.first { $0.concept.id == reference.recordID }?.concept.labels.first?.preferred ?? "개념 확인 필요"
    case .assertion: inventory.assertions.first { $0.assertion.id == reference.recordID }?.assertion.title ?? "주장 확인 필요"
    }
  }
  private func assertionQualifier(_ assertion: FolioKnowledgeAssertion) -> String {
    var parts = [assertion.state == .accepted ? "채택한 기록" : assertion.state == .retired ? "이전 기록" : "초안"]
    if assertion.polarity == .negated { parts.append("부정으로 기록") }
    if assertion.polarity == .unspecified { parts.append("극성 미판정") }
    if let value = assertion.value { parts.append("값 " + value.text) }
    if let unit = assertion.unit { parts.append("단위 " + unit.text) }
    if let edition = assertion.edition { parts.append("판본 " + edition.text) }
    return parts.joined(separator: " · ")
  }
  private func currentness(_ state: FolioKnowledgeRecordCurrentness) -> String {
    switch state {
    case .current: "연결한 원문을 현재 내용과 대조했습니다."
    case .notApplicable: "연결한 외부 인용이 없습니다."
    case .changed: "원문이나 연결이 바뀌어 다시 확인해야 합니다."
    case .inaccessible: "연결한 원문을 지금 읽을 수 없습니다."
    case .unknown: "연결한 원문의 상태를 확인하지 못했습니다."
    }
  }
}

private struct KnowledgeQuotation: Identifiable {
  let id = UUID()
  let title: String
  let text: String
}

private struct KnowledgeExportDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  let data: Data
  init(data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

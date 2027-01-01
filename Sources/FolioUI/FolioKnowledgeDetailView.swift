import FolioOntology
import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import SwiftUI

/// Stored wording remains readable; only the existing evidence reader opens an original.
struct FolioKnowledgeDetailView: View {
  let model: WikiAppModel
  @Bindable var window: WikiWindowState
  @Binding var navigationPath: [WikiWindowState.KnowledgeRoute]
  let inventory: WikiKnowledgeGraphInventory?
  let route: WikiWindowState.KnowledgeRoute
  var initialNode: WikiKnowledgeGraphNode? = nil
  @State private var sheet: Sheet?
  @State private var message: String?
  @State private var loadingSource = false
  @State private var sourceTask: Task<Void, Never>?
  @State private var neighborhood: WikiKnowledgeGraphNeighborhood?
  @State private var graphMessage: String?
  @State private var exactNode: WikiKnowledgeGraphNode?
  @State private var retirementTask: Task<Void, Never>?
  @State private var retiring = false
  @State private var visibleConnections = 20
  @State private var visibleDerived = 20
  @State private var visibleClaims = 20

  private struct LoadID: Hashable {
    let reference: RecordReference
    let generation: Int
    let fingerprint: String?
    let refresh: UUID
  }
  private var loadID: LoadID {
    .init(reference: reference, generation: model.workspaceGeneration,
      fingerprint: inventory?.fingerprint, refresh: window.knowledgeRefreshID)
  }
  private var graphInventory: WikiKnowledgeGraphInventory? { neighborhood?.inventory ?? inventory }

  private enum Sheet: Identifiable {
    case relation, thought, edit, source(FolioKnowledgeSourceSelection)
    var id: String {
      switch self { case .relation: "relation"; case .thought: "thought"; case .edit: "edit"; case .source(let selection): selection.id.uuidString }
    }
  }
  private var reference: RecordReference { route.reference }
  private var concept: WikiKnowledgeConceptRecord? {
    guard case .concept(let id) = route else { return nil }
    if case .concept(let record) = (exactNode ?? initialNode)?.record { return record }
    return inventory?.concepts.first { $0.concept.id == id }
  }
  private var assertion: WikiKnowledgeAssertionRecord? {
    guard case .assertion(let id) = route else { return nil }
    if case .assertion(let record) = (exactNode ?? initialNode)?.record { return record }
    return inventory?.assertions.first { $0.assertion.id == id }
  }
  private var title: String {
    concept.map { folioKnowledgeConceptName($0.concept) } ?? assertion.map { assertionTitle($0.assertion) } ?? "지식"
  }
  private var evidence: [WikiKnowledgeEvidence] {
    concept?.concept.mentions.map(\.evidence) ?? assertion?.assertion.allEvidence ?? []
  }
  private var personal: Bool {
    concept?.concept.provenance?.origin == .userAuthored || assertion?.assertion.provenance?.origin == .userAuthored || canEdit
  }
  private var accepted: Bool { concept?.concept.state == .accepted || assertion?.assertion.state == .accepted }
  private var canEdit: Bool {
    concept.map { folioKnowledgeCanEditPersonalConcept($0.concept) }
      ?? assertion.map { folioKnowledgeCanEditPersonalAssertion($0.assertion) } ?? false
  }
  private var connected: [WikiKnowledgeAssertionRecord] {
    graphInventory?.directRelations(involving: reference) ?? []
  }
  private var claims: [WikiKnowledgeAssertionRecord] {
    graphInventory?.claims(about: reference) ?? []
  }

  var body: some View {
    detailScroll
      .navigationTitle(concept.map { folioKnowledgeConceptName($0.concept) } ?? "주장")
      .toolbar { detailActions }
      .sheet(item: $sheet, content: sheetContent)
      .onChange(of: model.workspaceGeneration) { _, _ in sourceTask?.cancel(); retirementTask?.cancel(); sheet = nil }
      .onDisappear { sourceTask?.cancel(); retirementTask?.cancel() }
      .task(id: loadID) { await loadNeighborhood() }
  }

  private var detailScroll: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 24) {
        if concept == nil && assertion == nil {
          ContentUnavailableView("기록을 찾을 수 없습니다", systemImage: "questionmark.folder")
          Button("다시 불러오기") { window.knowledgeRefreshID = UUID() }
        } else { recordSections }
      }.frame(maxWidth: 720, alignment: .leading).padding(20).frame(maxWidth: .infinity)
    }
  }
  @ViewBuilder private var recordSections: some View {
    header
    if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
    if loadingSource { ProgressView("원문 확인 중…") }
    if retiring { ProgressView("철회 중…") }
    if let record = assertion { assertionContent(record.assertion) }
    relatedClaims
    sources
    connections
    derivedConnections
  }
  @ViewBuilder private var relatedClaims: some View {
    if !claims.isEmpty, let graphInventory {
      let states = graphInventory.assertionReviewStates
      let primary = claims.filter { states[$0.assertion.id]?.usable == true }
      let review = claims.filter { states[$0.assertion.id]?.usable != true }
      LazyVStack(alignment: .leading, spacing: 12) {
        if !primary.isEmpty {
          Text(concept == nil ? "변경 기록" : "주장").font(.headline)
          ForEach(primary.prefix(visibleClaims), id: \.assertion.id) { record in claimRow(record) }
        }
        if !review.isEmpty {
          DisclosureGroup("이전 판단과 재확인 · \(review.count)") {
            ForEach(review.prefix(visibleClaims), id: \.assertion.id) { record in claimRow(record) }
          }
        }
        if max(primary.count, review.count) > visibleClaims {
          Button("더 보기") { visibleClaims += 20 }.frame(minHeight: 44)
        }
      }
    }
  }
  private func claimRow(_ record: WikiKnowledgeAssertionRecord) -> some View {
    Button { navigationPath.append(.assertion(record.assertion.id)) } label: {
      VStack(alignment: .leading, spacing: 4) {
        Text(folioKnowledgeStatement(record.assertion)).multilineTextAlignment(.leading)
        let origin = folioKnowledgeOrigin(record.assertion.provenance, hasEvidence: !record.assertion.evidence.isEmpty)
        Text([graphInventory?.reviewState(for: record.assertion.id).label, origin].compactMap { $0 }.joined(separator: " · "))
          .font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }.buttonStyle(.plain)
  }
  @ToolbarContentBuilder private var detailActions: some ToolbarContent {
    ToolbarItem(placement: .primaryAction) {
      if accepted {
        Button("연결", systemImage: "link") { sheet = .relation }
          .disabled(graphInventory == nil || retiring || model.isBusy).accessibilityIdentifier("knowledge-connect")
      }
    }
    ToolbarItem(placement: .secondaryAction) {
      Menu("더 보기", systemImage: "ellipsis") {
        if concept?.concept.state == .accepted { Button("내 생각 추가", systemImage: "pencil") { sheet = .thought } }
        if canEdit { Button("수정", systemImage: "square.and.pencil") { sheet = .edit } }
        Button("자료에서 연결", systemImage: "doc.text.magnifyingglass") { model.openKnowledgeSearch(in: window) }
        if personal && accepted {
          Button("철회", systemImage: "minus.circle", role: .destructive, action: retire)
            .accessibilityIdentifier("knowledge-retire")
        }
      }
      .disabled(retiring || model.isBusy)
    }
  }
  @ViewBuilder private func sheetContent(_ selection: Sheet) -> some View {
    switch selection {
    case .relation:
      if let inventory = graphInventory {
        FolioKnowledgeRelationView(model: model, subject: reference, inventory: inventory,
          subjectNode: exactNode ?? initialNode) { savedID in
          window.knowledgeRefreshID = UUID(); navigationPath.append(.assertion(savedID))
        }
      }
    case .thought:
      FolioPersonalKnowledgeView(model: model, kind: .thought, conceptID: concept?.concept.id) { saved in
        window.knowledgeRefreshID = UUID(); navigationPath.append(saved)
      }
    case .edit:
      if let assertion, case .binary(let subject, _, _) = assertion.assertion.form {
        if let inventory = graphInventory {
          FolioKnowledgeRelationView(model: model, subject: subject, inventory: inventory, existing: assertion) { _ in
            window.knowledgeRefreshID = UUID()
          }
        } else {
          ContentUnavailableView("연결 정보를 다시 불러와 주세요", systemImage: "arrow.clockwise")
        }
      } else {
        FolioPersonalKnowledgeView(model: model, kind: concept == nil ? .thought : .concept,
          existingConcept: concept, existingAssertion: assertion) { _ in window.knowledgeRefreshID = UUID() }
      }
    case .source(let selection): FolioKnowledgeSourceView(selection: selection)
    }
  }
  @ViewBuilder private var derivedConnections: some View {
    if let neighborhood {
      let derived = (neighborhood.result.relations + neighborhood.classification.relations).filter { !$0.direct }
      if !derived.isEmpty || !neighborhood.validation.issues.isEmpty || !neighborhood.complete {
        LazyVStack(alignment: .leading, spacing: 12) {
          Text("계산된 연결").font(.headline)
          if !neighborhood.complete { Text("확인한 범위의 결과입니다.").font(.caption).foregroundStyle(.secondary) }
          ForEach(derived.prefix(visibleDerived), id: \.self) { relation in
            VStack(alignment: .leading, spacing: 8) {
              Button { open(relation.subject == reference ? relation.object : relation.subject) } label: {
                Text(relationSentence(relation.subject, predicateID: relation.predicateID,
                  object: relation.object, in: neighborhood.inventory)).multilineTextAlignment(.leading)
                  .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
              }.buttonStyle(.plain)
              DisclosureGroup("계산 근거") {
                ForEach(relation.proof, id: \.assertionID) { step in
                  Button { navigationPath.append(.assertion(step.assertionID)) } label: {
                    Text(relationSentence(step.subject, predicateID: step.predicateID,
                      object: step.object, in: neighborhood.inventory)).font(.callout).multilineTextAlignment(.leading)
                      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                  }
                }
              }.font(.caption)
            }
          }
          if derived.count > visibleDerived {
            Button("더 보기") { visibleDerived += 20 }.frame(minHeight: 44)
          }
          let details = neighborhood.inventory.diagnostics + neighborhood.result.diagnostics
            + neighborhood.classification.diagnostics + neighborhood.validation.issues.map(\.message)
          if !details.isEmpty {
            DisclosureGroup("계산에서 제외한 연결") {
              ForEach(Set(details).sorted(), id: \.self) { Text($0).font(.caption) }
            }.font(.caption).foregroundStyle(.secondary)
          }
        }
      }
    } else if let graphMessage {
      DisclosureGroup("연결을 확인하지 못했습니다") {
        Text(graphMessage).font(.caption).textSelection(.enabled)
      }.font(.caption).foregroundStyle(.secondary)
    }
  }
  private func relationSentence(_ subject: RecordReference, predicateID: String,
    object: RecordReference, in inventory: WikiKnowledgeGraphInventory) -> String {
    folioKnowledgeName(subject, in: inventory) + " → " + (inventory.predicates.first { $0.id == predicateID }?.label ?? "관계")
      + " → " + folioKnowledgeName(object, in: inventory)
  }
  private func loadNeighborhood() async {
    guard let workspace = model.workspace else { return }
    let submitted = loadID
    let selectedScope = inventory?.scope ?? .init()
    neighborhood = nil; graphMessage = nil; exactNode = nil
    visibleConnections = 20; visibleDerived = 20; visibleClaims = 20
    do {
      let node = try await workspace.knowledgeGraphNode(submitted.reference, documentID: selectedScope.documentID,
        includePersonal: selectedScope.includePersonal)
      guard submitted == loadID, !Task.isCancelled else { return }
      exactNode = node
      let result = try await workspace.knowledgeRelations(node: submitted.reference, maximumDepth: 16,
        scope: selectedScope, includeClassification: submitted.reference.kind == .concept)
      guard submitted == loadID, !Task.isCancelled else { return }
      neighborhood = result; graphMessage = nil
    } catch is CancellationError { }
    catch { if submitted == loadID { graphMessage = "연결 계산을 확인하지 못했습니다. " + error.localizedDescription } }
  }

  private func retire() {
    guard personal, accepted, !retiring, !model.isBusy,
      let revision = concept?.revision ?? assertion?.revision else { return }
    let submitted = loadID
    retiring = true; message = nil
    retirementTask = Task { @MainActor in
      defer { retiring = false; retirementTask = nil }
      let saved = await model.retireKnowledgeRecord(submitted.reference, expectedRevision: revision)
      guard submitted == loadID, !Task.isCancelled else { return }
      if saved { window.knowledgeRefreshID = UUID() }
      else { message = model.message ?? "철회하지 못했습니다." }
    }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 10) {
      if concept == nil { Text(title).font(.title2.bold()).textSelection(.enabled) }
      if let concept {
        if !concept.concept.domain.isEmpty { Text(concept.concept.domain).foregroundStyle(.secondary) }
        if let definition = concept.concept.definition {
          Text(definition.text).textSelection(.enabled)
        }
        if concept.concept.effectiveNodeKind != .concept {
          Text(folioKnowledgeKindName(concept.concept.effectiveNodeKind)).font(.caption).foregroundStyle(.secondary)
        }
        let aliases = concept.concept.labels.flatMap(\.aliases)
        if !aliases.isEmpty {
          DisclosureGroup("다른 이름") { Text(aliases.joined(separator: " · ")).font(.callout).textSelection(.enabled) }
        }
        Text(folioKnowledgeOrigin(concept.concept.provenance, hasEvidence: !evidence.isEmpty))
          .font(.caption).foregroundStyle(.secondary)
        if concept.concept.state == .retired { Text("철회한 기록").font(.caption).foregroundStyle(.secondary) }
      } else if let assertion {
        Text(folioKnowledgeOrigin(assertion.assertion.provenance, hasEvidence: !evidence.isEmpty))
          .font(.caption).foregroundStyle(.secondary)
        if assertion.assertion.state == .retired { Text("철회한 기록").font(.caption).foregroundStyle(.secondary) }
      }
      if let status = sourceStatus { Text(status).font(.caption).foregroundStyle(.secondary) }
    }
  }
  private var sourceStatus: String? {
    if let assertion, assertion.assertion.state == .accepted, let graphInventory {
      return graphInventory.reviewState(for: assertion.assertion.id).label
    }
    return switch exactNode?.evidenceCurrentness ?? inventory?.recordCurrentness[reference.recordID] {
    case .changed: "원문·연결 재확인 필요"
    case .inaccessible: "일부 원문·연결을 열 수 없음"
    case .unknown: "원문 확인 전"
    default: nil
    }
  }
  private var connections: some View {
    LazyVStack(alignment: .leading, spacing: 12) {
      Text("연결").font(.headline)
      let disputed = graphInventory?.disputedAssertionIDs ?? []
      if connected.contains(where: { disputed.contains($0.assertion.id) }) {
        Label("같은 관계에 긍정과 부정이 함께 기록되어 있습니다. 두 기록을 모두 추론에서 제외했습니다.",
          systemImage: "exclamationmark.triangle").font(.callout)
      }
      if personal && accepted {
        let count = connected.count + claims.count
        Text(graphInventory?.complete == true ? "채택한 참조 기록 \(count)개" : "확인한 참조 기록 \(count)개 · 일부 범위")
          .font(.caption).foregroundStyle(.secondary)
      }
      if connected.isEmpty {
        Text(graphInventory?.complete == true ? "아직 연결이 없습니다." : "확인한 범위에 연결이 없습니다.")
          .font(.callout).foregroundStyle(.secondary)
      }
      ForEach(connected.prefix(visibleConnections), id: \.assertion.id) { record in
        VStack(alignment: .leading, spacing: 6) {
          Button {
            guard case .binary(let subject, _, let object) = record.assertion.form,
              case .node(let target) = object else { return }
            open(subject == reference ? target : subject)
          } label: {
            Text(assertionTitle(record.assertion))
              .multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          }.buttonStyle(.plain)
          if let label = graphInventory?.reviewState(for: record.assertion.id).label {
            Text(label).font(.caption).foregroundStyle(.secondary)
          }
          if !record.assertion.conditions.isEmpty {
            Text(record.assertion.conditions.map(\.text).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
          }
          Button("기록 보기") { navigationPath.append(.assertion(record.assertion.id)) }
            .font(.caption).frame(minHeight: 32)
        }.accessibilityElement(children: .contain)
          .accessibilityLabel(assertionTitle(record.assertion))
      }
      if connected.count > visibleConnections {
        Button("더 보기") { visibleConnections += 20 }.frame(minHeight: 44)
      }
    }
  }
  @ViewBuilder private func assertionContent(_ value: WikiKnowledgeAssertion) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if case .binary(let subject, let predicateID, let object) = value.form {
        let predicate = (neighborhood?.inventory ?? inventory)?.predicates.first(where: { $0.id == predicateID })
        if let predicate {
          DisclosureGroup("관계 뜻") {
            Text(folioKnowledgePredicateHelp(predicate)).font(.callout).foregroundStyle(.secondary)
          }
        }
        Button { open(subject) } label: { Text(nodeName(subject)).multilineTextAlignment(.leading) }
        if case .node(let target) = object {
          Button { open(target) } label: { Text(nodeName(target)).multilineTextAlignment(.leading) }
        }
        if predicate?.label != value.statement.text {
          Text(value.statement.text).font(.callout).textSelection(.enabled)
        }
      }
      ForEach(Array(value.conditions.enumerated()), id: \.offset) { item in
        LabeledContent("조건") { Text(item.element.text).multilineTextAlignment(.leading) }
      }
      if let field = value.value { LabeledContent("값", value: field.text) }
      if let field = value.unit { LabeledContent("단위", value: field.text) }
      if let field = value.edition { LabeledContent("판본", value: field.text) }
    }
  }
  @ViewBuilder private var sources: some View {
    if !evidence.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        Text("자료").font(.headline)
        ForEach(evidence) { item in
          Button { openSource(item) } label: {
            Label {
              Text(item.source.title + " · " + item.displayLocation).multilineTextAlignment(.leading)
            } icon: { Image(systemName: "doc.text") }
              .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          }.disabled(loadingSource).accessibilityIdentifier("knowledge-detail-source-" + item.id)
        }
      }
    }
  }
  private func open(_ node: RecordReference) {
    navigationPath.append(node.kind == .concept ? .concept(node.recordID) : .assertion(node.recordID))
  }
  private func nodeName(_ reference: RecordReference) -> String {
    (neighborhood?.inventory ?? inventory).map { folioKnowledgeName(reference, in: $0) } ?? "연결한 기록"
  }
  private func assertionTitle(_ value: WikiKnowledgeAssertion) -> String {
    (neighborhood?.inventory ?? inventory).map { folioKnowledgeAssertionTitle(value, in: $0) } ?? folioKnowledgeStatement(value)
  }
  private func openSource(_ evidence: WikiKnowledgeEvidence) {
    guard !loadingSource, model.hasOpenWorkspace, let workspace = model.workspace else { return }
    let generation = model.workspaceGeneration
    loadingSource = true; message = nil
    sourceTask = Task { @MainActor in
      defer { loadingSource = false; sourceTask = nil }
      do {
        let selection = try await FolioKnowledgeSourceSelection.load(evidence, in: workspace)
        guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
        sheet = .source(selection)
      } catch is CancellationError { }
      catch { if generation == model.workspaceGeneration { message = "원문을 확인할 수 없습니다. " + error.localizedDescription } }
    }
  }
}

import FolioOntology
import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import SwiftUI

/// One sentence, one explicit save; schema and record commits stay with the model.
struct FolioKnowledgeRelationView: View {
  let model: WikiAppModel
  let subject: RecordReference
  let existing: WikiKnowledgeAssertionRecord?
  let subjectNode: WikiKnowledgeGraphNode?
  let onSaved: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var inventory: WikiKnowledgeGraphInventory
  @State private var draft: FolioKnowledgeDraft
  @State private var query = ""
  @State private var loaded = false
  @State private var saving = false
  @State private var completed = false
  @State private var message: String?
  @State private var editor: Editor?
  @State private var task: Task<Void, Never>?
  @State private var targetNodes: [WikiKnowledgeGraphNode] = []
  @State private var selectedTargetNode: WikiKnowledgeGraphNode?
  @State private var targetCursor: String?
  @State private var loadingTargets = false
  @State private var loadingMoreTargets = false
  @State private var targetMessage: String?
  @State private var targetTask: Task<Void, Never>?
  @State private var admittedSubject: WikiKnowledgeGraphNode?
  private let generation: Int
  private static let custom = "custom"
  private enum Editor: String, Identifiable {
    case concept, evidence
    var id: Self { self }
  }
  private struct Target: Identifiable {
    let node: WikiKnowledgeGraphNode
    let reference: RecordReference
    let name: String
    let detail: String
    let kind: EndpointKind
    let revision: String
    var id: String { reference.id }
  }
  private struct TargetRequest: Hashable {
    let query: String
    let predicateID: String
    let fingerprint: String
    let loaded: Bool
  }

  init(model: WikiAppModel, subject: RecordReference, inventory: WikiKnowledgeGraphInventory,
    existing: WikiKnowledgeAssertionRecord? = nil, subjectNode: WikiKnowledgeGraphNode? = nil,
    onSaved: @escaping (String) -> Void) {
    self.model = model; self.subject = subject; self.onSaved = onSaved; generation = model.workspaceGeneration
    self.existing = existing
    self.subjectNode = subjectNode
    _admittedSubject = State(initialValue: subjectNode)
    _inventory = State(initialValue: inventory)
    var initial = FolioKnowledgeDraft(kind: .relation)
    initial.subject = subject; initial.schemaRevision = inventory.schemaRevision
    if let revision = subjectNode?.revision ?? folioKnowledgeRevision(subject, in: inventory) {
      initial.expectedRevisions[subject.recordID] = revision
    }
    if let existing, case .binary(_, let predicateID, let object) = existing.assertion.form {
      initial.id = existing.assertion.id; initial.predicateID = predicateID; initial.target = object.node
      initial.polarity = existing.assertion.polarity
      initial.condition = existing.assertion.conditions.map(\.text).joined(separator: "\n")
      initial.evidence = existing.assertion.allEvidence
      initial.expectedRevisions[existing.assertion.id] = existing.revision
      if let target = object.node, let revision = folioKnowledgeRevision(target, in: inventory) {
        initial.expectedRevisions[target.recordID] = revision
      }
    }
    _draft = State(initialValue: initial)
  }
  private var key: String { existing.map { "relation:edit:" + $0.assertion.id } ?? "relation:" + subject.id }
  private var subjectKind: EndpointKind? {
    if let node = admittedSubject, node.reference == subject {
      return node.nodeKind.map(EndpointKind.init) ?? .assertion
    }
    return folioKnowledgeEndpointKind(subject, in: inventory)
  }
  private var subjectName: String {
    admittedSubject?.reference == subject ? admittedSubject?.title ?? "지식" : folioKnowledgeName(subject, in: inventory)
  }
  private var predicates: [PredicateDefinition] {
    guard inventory.schemaReadable else { return [] }
    return (inventory.profileIdentity == nil ? OntologyProfile.personal.predicates : inventory.predicates)
      .filter { subjectKind.map($0.subjectKinds.contains) ?? false }
  }
  private var predicate: PredicateDefinition? { predicates.first { $0.id == draft.predicateID } }
  private var customPredicate: Bool { draft.predicateID == Self.custom }
  private var selectedTarget: Target? {
    if let selectedTargetNode, selectedTargetNode.reference == draft.target { return target(selectedTargetNode) }
    return matchingTargets.first { $0.reference == draft.target }
  }
  private var matchingTargets: [Target] { targetNodes.compactMap(target) }
  private func target(_ node: WikiKnowledgeGraphNode) -> Target? {
    guard node.reference != subject, node.state == "accepted", let subjectKind else { return nil }
    let kind = node.nodeKind.map(EndpointKind.init) ?? .assertion
    guard customPredicate || predicate?.allows(subject: subjectKind, object: kind) == true else { return nil }
    let detail: String
    switch node.record {
    case .concept(let record):
      detail = [record.concept.domain, record.concept.effectiveNodeKind == .concept ? "" : folioKnowledgeKindName(record.concept.effectiveNodeKind),
        record.concept.definition?.text ?? ""]
        .filter { !$0.isEmpty }.joined(separator: " · ")
    case .assertion: detail = "주장"
    }
    return .init(node: node, reference: node.reference, name: node.title, detail: detail, kind: kind, revision: node.revision)
  }
  private var targetRequest: TargetRequest {
    .init(query: query.trimmingCharacters(in: .whitespacesAndNewlines), predicateID: draft.predicateID,
      fingerprint: inventory.fingerprint, loaded: loaded)
  }
  private var allowedKinds: Set<EndpointKind> {
    Set(customPredicate ? [.concept, .class, .individual, .assertion] : predicate?.objectKinds ?? [])
  }
  private var targetRecordKinds: Set<RecordReference.Kind> {
    var kinds: Set<RecordReference.Kind> = []
    if allowedKinds.contains(.assertion) { kinds.insert(.assertion) }
    if !allowedKinds.isDisjoint(with: [.concept, .class, .individual]) { kinds.insert(.concept) }
    return kinds
  }
  private var targetNodeKinds: Set<ConceptKind> {
    if allowedKinds.contains(.assertion) { return [] }
    return Set(ConceptKind.allCases.filter { allowedKinds.contains(.init($0)) })
  }
  private var canSave: Bool {
    loaded && !saving && inventory.schemaReadable && subjectKind != nil && selectedTarget != nil
      && !needsReview
      && (predicate != nil || (customPredicate && !draft.customPredicateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !draft.customPredicateDefinition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
  }
  private var needsReview: Bool {
    guard loaded else { return false }
    if draft.schemaRevision != inventory.schemaRevision { return true }
    if draft.expectedRevisions[subject.recordID] != (admittedSubject?.revision ?? folioKnowledgeRevision(subject, in: inventory)) { return true }
    if let target = selectedTarget, draft.expectedRevisions[target.reference.recordID] != target.revision { return true }
    return false
  }
  private var predicateSelection: Binding<String> {
    Binding(get: { draft.predicateID }, set: { value in
      draft.predicateID = value; draft.schemaRevision = inventory.schemaRevision
      if selectedTarget == nil { draft.target = nil }
    })
  }
  private var sentence: String {
    subjectName + " → "
      + (customPredicate ? draft.customPredicateName : predicate?.label ?? "관계") + " → " + (selectedTarget?.name ?? "대상")
  }

  var body: some View {
    NavigationStack {
      Form {
        subjectSection
        reviewStatus
        targetSection
        selectedSection
        errorSection
        if saving { ProgressView("저장 중…") }
      }
      .disabled(saving || !loaded)
      .navigationTitle("연결")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() }.disabled(saving) }
        ToolbarItem(placement: .confirmationAction) {
          Button("저장", action: save).disabled(!canSave).accessibilityIdentifier("knowledge-relation-save")
        }
      }
      .interactiveDismissDisabled(saving)
      .task {
        guard !loaded else { return }
        do { if let saved = try model.knowledgeDraft(for: key) { draft = saved }; loaded = true }
        catch { message = error.localizedDescription }
      }
      .onChange(of: draft) { _, _ in persist() }
      .onChange(of: model.workspaceGeneration) { _, _ in task?.cancel(); dismiss() }
      .onDisappear { persist(); task?.cancel(); targetTask?.cancel() }
      .task(id: targetRequest) { await loadTargets(targetRequest) }
      .sheet(item: $editor, content: editorContent)
    }.folioSheetSize(width: 600, height: 600)
  }
  private var subjectSection: some View {
    Section {
      Text(subjectName).font(.headline).textSelection(.enabled)
      Picker("관계", selection: predicateSelection) {
        Text("관계 선택").tag("")
        ForEach(predicates) { Text($0.label).tag($0.id) }
        Text("직접 만들기…").tag(Self.custom)
      }.accessibilityIdentifier("knowledge-relation-predicate")
      if customPredicate {
        TextField("관계 이름", text: $draft.customPredicateName)
        TextField("어떤 연결인가요", text: $draft.customPredicateDefinition, axis: .vertical).lineLimit(2...4)
      } else if let predicate { Text(folioKnowledgePredicateHelp(predicate)).font(.caption).foregroundStyle(.secondary) }
    }
  }
  @ViewBuilder private var reviewStatus: some View {
    if !inventory.schemaReadable {
      Text("관계 정의를 확인할 수 없습니다. 현재 내용을 다시 불러와 주세요.").font(.callout).foregroundStyle(.secondary)
      Button("다시 불러오기") { reload() }
    }
    if needsReview {
      Text("관계·대상이 바뀌었습니다. 다시 선택해 주세요.").font(.callout).foregroundStyle(.secondary)
    }
  }
  @ViewBuilder private var targetSection: some View {
    if predicate != nil || customPredicate {
      Section("대상") {
        TextField("이름으로 찾기", text: $query).accessibilityIdentifier("knowledge-relation-target-search")
        if loadingTargets { ProgressView("대상 찾는 중…") }
        ForEach(matchingTargets, content: targetRow)
        if let targetMessage { Text(targetMessage).font(.caption).foregroundStyle(.secondary) }
        if matchingTargets.isEmpty && !loadingTargets && targetCursor == nil {
          Text("확인한 범위에 일치하는 대상이 없습니다.").foregroundStyle(.secondary)
        }
        if targetCursor != nil {
          Button(action: loadMoreTargets) {
            if loadingMoreTargets { ProgressView() } else { Text("대상 더 보기") }
          }.disabled(loadingMoreTargets)
        }
        Button("새 개념 만들기", systemImage: "plus") { editor = .concept }
      }
    }
  }
  private func targetRow(_ target: Target) -> some View {
    Button { select(target) } label: {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(target.name).multilineTextAlignment(.leading)
          if !target.detail.isEmpty { Text(target.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
        }.frame(maxWidth: .infinity, alignment: .leading)
        if draft.target == target.reference { Image(systemName: "checkmark").accessibilityHidden(true) }
      }.frame(minHeight: 44).contentShape(.rect)
    }.buttonStyle(.plain).accessibilityAddTraits(draft.target == target.reference ? .isSelected : [])
  }
  @ViewBuilder private var selectedSection: some View {
    if selectedTarget != nil {
      Section {
        Picker("관계 판단", selection: Binding(get: { draft.polarity ?? .affirmed }, set: { draft.polarity = $0 })) {
          Text("긍정").tag(AssertionPolarity.affirmed)
          Text("부정").tag(AssertionPolarity.negated)
          Text("미정").tag(AssertionPolarity.unspecified)
        }.pickerStyle(.segmented)
        Text(sentence).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("knowledge-relation-sentence")
        Text(folioKnowledgeOrigin(existing?.assertion.provenance ?? .init(origin: .userAuthored), hasEvidence: !draft.evidence.isEmpty))
          .font(.caption).foregroundStyle(.secondary)
      }
      DisclosureGroup("조건·자료 근거") {
        TextField("적용 조건 · 선택", text: $draft.condition, axis: .vertical).lineLimit(2...5)
        ForEach(draft.evidence, content: evidenceRow)
        Button("자료에서 근거 추가", systemImage: "doc.text.magnifyingglass") { editor = .evidence }
      }
    }
  }
  private func evidenceRow(_ evidence: WikiKnowledgeEvidence) -> some View {
    HStack(alignment: .top) {
      Text(evidence.source.title + " · " + evidence.displayLocation).font(.callout)
      Spacer()
      Button("제거", systemImage: "xmark") { draft.evidence.removeAll { $0.id == evidence.id } }
        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
    }
  }
  @ViewBuilder private var errorSection: some View {
    if let message {
      Section {
        Text(message).font(.callout).foregroundStyle(.secondary)
        Button("현재 내용 다시 불러오기") { reload() }
      }
    }
  }
  @ViewBuilder private func editorContent(_ selection: Editor) -> some View {
    switch selection {
    case .concept:
      FolioPersonalKnowledgeView(model: model, kind: .concept, initialNodeKind: newTargetKind) { route in
        guard case .concept(let id) = route else { return }
        reload(selecting: .init(kind: .concept, recordID: id))
      }
    case .evidence:
      FolioKnowledgeQueryView(model: model, onSelectEvidence: { evidence in
        guard generation == model.workspaceGeneration else { return }
        if !draft.evidence.contains(where: { $0.id == evidence.id }) { draft.evidence.append(evidence) }
      })
    }
  }
  private var newTargetKind: ConceptKind {
    if predicate?.objectKinds == [.class] { return .class }
    if predicate?.objectKinds == [.individual] { return .individual }
    return .concept
  }
  private func select(_ target: Target) {
    selectedTargetNode = target.node
    draft.target = target.reference
    draft.expectedRevisions[target.reference.recordID] = target.revision
    if let revision = admittedSubject?.revision ?? folioKnowledgeRevision(subject, in: inventory) { draft.expectedRevisions[subject.recordID] = revision }
    draft.schemaRevision = inventory.schemaRevision
  }
  private func loadTargets(_ submitted: TargetRequest) async {
    guard submitted.loaded, inventory.schemaReadable, (predicate != nil || customPredicate),
      let workspace = model.workspace else { return }
    loadingTargets = true; targetMessage = nil; targetCursor = nil; targetTask?.cancel()
    defer { if submitted == targetRequest { loadingTargets = false } }
    do {
      if !submitted.query.isEmpty { try await Task.sleep(for: .milliseconds(180)) }
      guard submitted == targetRequest else { return }
      let page = try await workspace.knowledgeGraphNodes(query: submitted.query.isEmpty ? nil : submitted.query,
        nodeKinds: targetNodeKinds, recordKinds: targetRecordKinds, documentID: inventory.scope.documentID,
        includePersonal: inventory.scope.includePersonal, limit: 50)
      guard generation == model.workspaceGeneration, !Task.isCancelled, submitted == targetRequest else { return }
      targetNodes = page.nodes; targetCursor = page.nextCursor
      if !page.diagnostics.isEmpty { targetMessage = "일부 대상을 확인하지 못했습니다." }
      if let selected = draft.target {
        do {
          let node = try await workspace.knowledgeGraphNode(selected, documentID: inventory.scope.documentID,
            includePersonal: inventory.scope.includePersonal)
          guard generation == model.workspaceGeneration, !Task.isCancelled, submitted == targetRequest else { return }
          selectedTargetNode = node
        } catch is CancellationError { throw CancellationError() }
        catch {
          guard generation == model.workspaceGeneration, submitted == targetRequest else { return }
          selectedTargetNode = nil; targetNodes.removeAll { $0.reference == selected }
          targetMessage = "선택한 대상을 확인할 수 없습니다. 다른 대상을 선택해 주세요."
        }
      }
    } catch is CancellationError { }
    catch {
      if generation == model.workspaceGeneration, submitted == targetRequest {
        targetMessage = error.localizedDescription; targetNodes = []
      }
    }
  }
  private func loadMoreTargets() {
    guard !loadingMoreTargets, let cursor = targetCursor, let workspace = model.workspace else { return }
    let submitted = targetRequest
    loadingMoreTargets = true
    targetTask = Task { @MainActor in
      defer { if submitted == targetRequest { loadingMoreTargets = false }; targetTask = nil }
      do {
        let page = try await workspace.knowledgeGraphNodes(query: submitted.query.isEmpty ? nil : submitted.query,
          nodeKinds: targetNodeKinds, recordKinds: targetRecordKinds, documentID: inventory.scope.documentID,
          includePersonal: inventory.scope.includePersonal, cursor: cursor, limit: 50)
        guard generation == model.workspaceGeneration, !Task.isCancelled, submitted == targetRequest else { return }
        let known = Set(targetNodes.map(\.id)); targetNodes += page.nodes.filter { !known.contains($0.id) }
        targetCursor = page.nextCursor
        if !page.diagnostics.isEmpty { targetMessage = "일부 대상을 확인하지 못했습니다." }
      } catch is CancellationError { }
      catch { if generation == model.workspaceGeneration, submitted == targetRequest { targetMessage = error.localizedDescription } }
    }
  }
  private func persist() {
    guard loaded, !completed, generation == model.workspaceGeneration else { return }
    do { try model.storeKnowledgeDraft(draft, for: key) }
    catch { message = error.localizedDescription }
  }
  private func reload(selecting reference: RecordReference? = nil) {
    guard !saving, let workspace = model.workspace else { return }
    task?.cancel()
    task = Task { @MainActor in
      defer { task = nil }
      do {
        let current = try await workspace.knowledgeGraphInventory(documentID: nil, includePersonal: true)
        guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
        inventory = current
        admittedSubject = try await workspace.knowledgeGraphNode(subject, documentID: inventory.scope.documentID,
          includePersonal: inventory.scope.includePersonal)
        guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
        if let reference {
          let node = try await workspace.knowledgeGraphNode(reference, documentID: inventory.scope.documentID,
            includePersonal: inventory.scope.includePersonal)
          guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
          if let target = target(node) { select(target); query = "" }
        }
        else { message = "변경된 관계와 대상을 다시 선택해 주세요." }
      } catch is CancellationError { }
      catch { if generation == model.workspaceGeneration { message = error.localizedDescription } }
    }
  }
  private func save() {
    guard canSave, let target = selectedTarget, let subjectKind, generation == model.workspaceGeneration else { return }
    let definition: PredicateDefinition?
    if customPredicate {
      definition = .init(id: draft.customPredicateID, label: draft.customPredicateName,
        definition: draft.customPredicateDefinition, subjectKinds: [subjectKind], objectKinds: [target.kind])
    } else { definition = nil }
    let submitted = draft
    let original = existing?.assertion.conditions.map(\.text) ?? []
    let conditions = submitted.condition == original.joined(separator: "\n") ? original
      : submitted.condition.split(whereSeparator: \.isNewline).map(String.init)
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    saving = true; message = nil; persist()
    task = Task { @MainActor in
      defer { saving = false; task = nil }
      let saved = await model.saveKnowledgeBinaryRelation(id: submitted.id, subject: subject,
        predicateID: definition?.id ?? submitted.predicateID, object: target.reference,
        expectedConceptRevisions: submitted.expectedRevisions.filter { $0.key == subject.recordID || $0.key == target.reference.recordID },
        schemaRevision: submitted.schemaRevision,
        predicateDefinition: definition, polarity: submitted.polarity ?? .affirmed,
        conditions: conditions,
        evidence: submitted.evidence, expectedRevision: submitted.expectedRevisions[submitted.id])
      guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
      if saved {
        completed = true
        do { try model.removeKnowledgeDraft(for: key) }
        catch { model.message = error.localizedDescription }
        onSaved(submitted.id); dismiss()
      } else { message = model.message ?? "연결을 저장하지 못했습니다." }
    }
  }
}

func folioKnowledgeRevision(_ reference: RecordReference, in inventory: WikiKnowledgeGraphInventory) -> String? {
  switch reference.kind {
  case .concept: inventory.concepts.first { $0.concept.id == reference.recordID }?.revision
  case .assertion: inventory.assertions.first { $0.assertion.id == reference.recordID }?.revision
  }
}
func folioKnowledgeEndpointKind(_ reference: RecordReference,
  in inventory: WikiKnowledgeGraphInventory) -> EndpointKind? {
  switch reference.kind {
  case .concept: inventory.concepts.first { $0.concept.id == reference.recordID }.map { .init($0.concept.effectiveNodeKind) }
  case .assertion: inventory.assertions.contains { $0.assertion.id == reference.recordID } ? .assertion : nil
  }
}

import Foundation
import FolioKnowledgeApple
import SwiftUI

/// One explicit link to an admitted original; an existing Concept keeps its identity.
struct FolioKnowledgeConceptView: View {
  let model: WikiAppModel
  let evidence: WikiKnowledgeEvidence
  let onSaved: (() -> Void)?
  private let generation: Int
  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  @State private var aliases = ""
  @State private var domain = ""
  @State private var target: Target
  @State private var loading = true
  @State private var inventoryComplete = false
  @State private var saving = false
  @State private var message: String?
  @State private var task: Task<Void, Never>?
  @State private var records: [WikiKnowledgeConceptRecord] = []

  private enum Target: Hashable { case choose, new, existing(String) }

  init(model: WikiAppModel, evidence: WikiKnowledgeEvidence, initialName: String,
    initialConceptID: String? = nil, onSaved: (() -> Void)? = nil) {
    self.model = model; self.evidence = evidence; generation = model.workspaceGeneration
    self.onSaved = onSaved
    _name = State(initialValue: initialName)
    _target = State(initialValue: initialConceptID.map(Target.existing) ?? .new)
  }

  private var existing: WikiKnowledgeConceptRecord? {
    guard case .existing(let id) = target else { return nil }
    return records.first { $0.concept.id == id }
  }
  private var hasExistingTarget: Bool { if case .existing = target { true } else { false } }
  private var effectiveName: String { existing?.concept.labels.first?.preferred ?? name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var effectiveDomain: String {
    if let existing, !existing.concept.domain.isEmpty { return existing.concept.domain }
    return domain.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  private var unchangedLink: Bool {
    existing?.concept.mentions.contains { $0.evidence == evidence } == true
      && aliases.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && effectiveDomain == existing?.concept.domain
  }
  private var canSave: Bool {
    guard !loading, !saving, model.hasOpenWorkspace, generation == model.workspaceGeneration,
      !effectiveName.isEmpty else { return false }
    switch target {
    case .choose: return false
    case .new: return inventoryComplete
    case .existing: return existing != nil
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        if loading { ProgressView("기존 용어 확인 중…") }
        Section {
          if !hasExistingTarget {
            TextField("용어", text: $name).accessibilityIdentifier("concept-name")
          }
          if !matchingRecords.isEmpty {
            Picker("연결 대상", selection: $target) {
              if target == .choose { Text("대상을 선택하세요").tag(Target.choose) }
              Text("새 용어로 저장").tag(Target.new)
              ForEach(matchingRecords, id: \.concept.id) { record in
                Text(record.concept.labels[0].preferred + (record.concept.domain.isEmpty ? "" : " · " + record.concept.domain)
                  + (record.concept.mentions.first.map { " · " + $0.evidence.source.title } ?? ""))
                  .tag(Target.existing(record.concept.id))
              }
            }.accessibilityIdentifier("concept-target")
          }
          if unchangedLink { Text("이미 연결한 원문입니다.").font(.callout).foregroundStyle(.secondary) }
          DisclosureGroup(existing == nil ? "다른 이름·구분" : "다른 이름 추가") {
            TextField("다른 이름 · 쉼표로 구분", text: $aliases).accessibilityIdentifier("concept-aliases")
            if existing?.concept.domain.isEmpty != false {
              TextField("분야 또는 구분 · 선택", text: $domain)
            }
          }
        }
        Section("연결할 원문") {
          Text(evidence.source.title + " · " + evidence.displayLocation).font(.subheadline)
          Text(verbatim: evidence.text).textSelection(.enabled)
        }
        if saving { ProgressView("저장 중…") }
      }
      .disabled(saving || loading || (hasExistingTarget && existing == nil))
      .safeAreaInset(edge: .top, spacing: 0) {
        if let message {
          Text(message).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.background)
        }
      }
      .navigationTitle("용어 연결")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() }.disabled(saving) }
        ToolbarItem(placement: .confirmationAction) {
          if !unchangedLink {
            Button("저장", action: save).disabled(!canSave).accessibilityIdentifier("concept-save")
          }
        }
      }
      .interactiveDismissDisabled(saving)
      .onDisappear { task?.cancel() }
      .onChange(of: model.workspaceGeneration) { _, _ in task?.cancel(); dismiss() }
      .onChange(of: name) { _, _ in target = matchingRecords.isEmpty ? .new : .choose }
      .task { await load() }
    }.folioSheetSize(width: 540, height: 480)
  }

  private var matchingRecords: [WikiKnowledgeConceptRecord] {
    let key = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    return records.filter { record in
      if case .existing(let id) = target, record.concept.id == id { return true }
      return !key.isEmpty && record.concept.labels.contains { label in
        ([label.preferred] + label.aliases).contains { $0.precomposedStringWithCanonicalMapping.lowercased() == key }
      }
    }
  }

  private func load() async {
    guard let workspace = model.workspace else { return }
    do {
      let inventory = try await workspace.knowledgeConceptInventory()
      guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
      records = inventory.records.filter { $0.concept.state == .accepted }
      inventoryComplete = inventory.diagnostics.isEmpty
      if case .existing = target, existing == nil {
        message = "선택한 용어를 확인할 수 없습니다. 다시 검색해 주세요."
      } else if !inventoryComplete {
        message = "일부 기존 용어를 확인하지 못했습니다. 새 용어를 만들기 전에 기존 기록을 확인해 주세요."
      }
      if target == .new, !matchingRecords.isEmpty { target = .choose }
    } catch is CancellationError { return }
    catch { message = "기존 용어를 확인하지 못했습니다. " + error.localizedDescription }
    if generation == model.workspaceGeneration, !Task.isCancelled { loading = false }
  }

  private func save() {
    guard canSave else { return }
    saving = true; message = nil
    let preferred = effectiveName, selected = existing, selectedDomain = effectiveDomain
    var seen = Set([preferred])
    let alternatives = aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
    task = Task { @MainActor in
      defer { saving = false; task = nil }
      let saved = await model.saveKnowledgeConcept(name: preferred, aliases: alternatives,
        domain: selectedDomain, evidence: evidence, existing: selected)
      guard generation == model.workspaceGeneration, !Task.isCancelled else { return }
      if saved { onSaved?(); dismiss() }
      else { message = model.message ?? "지금은 용어를 저장할 수 없습니다." }
    }
  }
}

import FolioKnowledge
import FolioKnowledgeApple
import SwiftUI

struct FolioKnowledgeMapView: View {
  let model: WikiAppModel
  let window: WikiWindowState
  @Environment(\.dismiss) private var dismiss
  @State private var path: [WikiWindowState.KnowledgeRoute] = []
  @State private var page: WikiKnowledgeMapPage?
  @State private var focus: WikiKnowledgeNodeReference?
  @State private var query = ""
  @State private var depth = 1
  @State private var cursor: String?
  @State private var canGoBack = false
  @State private var history: [String?] = []
  @State private var message: String?
  @State private var loading = true
  @State private var showingComputed = false
  @State private var computed: WikiKnowledgeGraphNeighborhood?

  private struct Request: Hashable {
    let revision: String?
    let refresh: UUID
    let focus: WikiKnowledgeNodeReference?
    let query: String
    let depth: Int
    let cursor: String?
    let computed: Bool
  }

  private var request: Request {
    .init(revision: model.snapshot?.revision, refresh: window.knowledgeRefreshID, focus: focus,
      query: query, depth: depth, cursor: cursor, computed: showingComputed)
  }

  var body: some View {
    NavigationStack(path: $path) {
      List {
        Section {
          TextField("지도에서 이름 찾기", text: $query)
          if focus != nil {
            Button("전체 지도", systemImage: "arrow.uturn.backward") { focus = nil }
            Picker("주변 범위", selection: $depth) {
              Text("1단계").tag(1)
              Text("2단계").tag(2)
            }.pickerStyle(.segmented)
            Toggle("계산된 연결", isOn: $showingComputed)
          }
        }
        if loading { ProgressView("채택한 연결 확인 중") }
        if let message { Text(message).foregroundStyle(.secondary) }
        if let page {
          if !page.nodes.isEmpty {
            Section {
              FolioKnowledgeMapDiagram(nodes: page.nodes, edges: page.connections, focus: focus) { focus = $0 }
            }
            Section("기록") {
              ForEach(page.nodes) { node in
                HStack {
                  Button(node.title) { focus = node.reference }.buttonStyle(.plain)
                  Spacer()
                  NavigationLink(value: route(node.reference)) {
                    Label("열기", systemImage: "arrow.right").labelStyle(.iconOnly)
                  }.accessibilityLabel(node.title + " 상세 열기")
                }
              }
            }
          } else if !loading { Text("이 범위에서 확인한 지식 기록이 없습니다.") }
          if !page.connections.isEmpty {
            Section("직접 기록한 관계") {
              ForEach(page.connections) { edge in
                NavigationLink(value: WikiWindowState.KnowledgeRoute.assertion(edge.id)) {
                  VStack(alignment: .leading, spacing: 3) {
                    Text("\(title(edge.subject, in: page)) → \(title(edge.object, in: page))")
                    Text(connectionLabel(edge)).font(.callout).foregroundStyle(.secondary)
                  }
                }
              }
            }
          }
          if let computed, showingComputed {
            Section("계산된 연결") {
              ForEach(Array(computed.result.relations.filter { !$0.direct }.prefix(20).enumerated()), id: \.offset) { _, relation in
                DisclosureGroup(computedTitle(relation, inventory: computed.inventory)) {
                  ForEach(Array(relation.proof.enumerated()), id: \.offset) { _, step in
                    NavigationLink("전제 주장 열기", value: WikiWindowState.KnowledgeRoute.assertion(step.assertionID))
                  }
                }
              }
            }
          }
          if page.nextCursor != nil || canGoBack || !page.complete {
            Section {
              if let next = page.nextCursor {
                Button("다음 기록") {
                  history.append(cursor)
                  canGoBack = true
                  cursor = next
                }
              }
              if canGoBack {
                Button("이전 기록") {
                  cursor = history.removeLast()
                  canGoBack = !history.isEmpty
                }
              }
              if !page.complete { Text("확인한 범위의 연결을 표시합니다.").font(.caption) }
              if page.omittedConnections > 0 {
                Text("확인할 수 없거나 표시 범위를 넘은 연결 \(page.omittedConnections)개").font(.caption)
              }
            }
          }
        }
      }
      .navigationTitle("개인 지식 지도")
      .navigationDestination(for: WikiWindowState.KnowledgeRoute.self) {
        FolioKnowledgeDetailView(model: model, window: window, navigationPath: $path, inventory: nil, route: $0)
      }
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
    }
    .task(id: request) { await load(request) }
    .onChange(of: focus) { _, _ in resetCursor() }
    .onChange(of: query) { _, _ in resetCursor() }
    .onChange(of: depth) { _, _ in resetCursor() }
    .onChange(of: model.snapshot?.revision) { _, _ in resetCursor() }
    .onChange(of: window.knowledgeRefreshID) { _, _ in resetCursor() }
    .onChange(of: model.hasOpenWorkspace) { _, open in if !open { dismiss() } }
    .onChange(of: model.workspaceGeneration) { _, _ in dismiss() }
    .folioSheetSize(width: 800, height: 760)
  }

  private func resetCursor() { cursor = nil; history = []; canGoBack = false }

  private func load(_ input: Request) async {
    guard let workspace = model.workspace else { return }
    loading = true
    defer { if input == request { loading = false } }
    message = nil; page = nil; computed = nil
    do {
      let result = try await workspace.knowledgeMapPage(focus: input.focus,
        query: input.query.trimmingCharacters(in: .whitespacesAndNewlines), depth: input.depth,
        cursor: input.cursor, limit: 12)
      guard !Task.isCancelled, input == request, model.workspace === workspace else { return }
      page = result
      if input.computed, let focus = input.focus {
        let relations = try await workspace.knowledgeGraphRelations(node: focus)
        if !Task.isCancelled, input == request, model.workspace === workspace { computed = relations }
      }
    } catch is CancellationError {}
    catch {
      guard !Task.isCancelled, input == request else { return }
      if input.cursor != nil { resetCursor() }
      else { message = error.localizedDescription }
    }
  }

  private func route(_ reference: WikiKnowledgeNodeReference) -> WikiWindowState.KnowledgeRoute {
    reference.kind == .assertion ? .assertion(reference.recordID) : .concept(reference.recordID)
  }

  private func title(_ ref: WikiKnowledgeNodeReference, in page: WikiKnowledgeMapPage) -> String {
    page.nodes.first { $0.reference == ref }?.title ?? ref.recordID
  }

  private func connectionLabel(_ edge: WikiKnowledgeMapPage.Connection) -> String {
    let claim = edge.record.assertion
    return [edge.predicate.label, claim.polarity == .negated ? "부정" : claim.polarity == .unspecified ? "극성 미정" : nil,
      claim.conditions.isEmpty ? nil : "조건 있음"].compactMap { $0 }.joined(separator: " · ")
  }

  private func computedTitle(_ relation: WikiKnowledgeGraphRelation, inventory: WikiKnowledgeGraphInventory) -> String {
    let predicate = inventory.predicates.first { $0.id == relation.predicateID }?.label ?? "관계"
    return predicate + " · " + folioKnowledgeName(relation.object, in: inventory)
  }
}

private struct FolioKnowledgeMapDiagram: View {
  let nodes: [WikiKnowledgeGraphNode]
  let edges: [WikiKnowledgeMapPage.Connection]
  let focus: WikiKnowledgeNodeReference?
  let select: (WikiKnowledgeNodeReference) -> Void

  var body: some View {
    GeometryReader { geometry in
      let diameter = min(geometry.size.width, geometry.size.height)
      let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
      let points = positions(center: center, radius: max(1, diameter / 2 - 35))
      Canvas { context, _ in
        for edge in edges {
          guard let from = points[edge.subject], let to = points[edge.object] else { continue }
          let vector = CGVector(dx: to.x - from.x, dy: to.y - from.y)
          let distance = hypot(vector.dx, vector.dy)
          guard distance > 30 else { continue }
          let ux = vector.dx / distance
          let uy = vector.dy / distance
          let end = CGPoint(x: to.x - 14 * ux, y: to.y - 14 * uy)
          var path = Path()
          path.move(to: from); path.addLine(to: end)
          if edge.predicate.rule != .symmetric {
            path.move(to: CGPoint(x: end.x - 7 * ux + 4 * uy, y: end.y - 7 * uy - 4 * ux))
            path.addLine(to: end)
            path.addLine(to: CGPoint(x: end.x - 7 * ux - 4 * uy, y: end.y - 7 * uy + 4 * ux))
          }
          let qualified = edge.record.assertion.polarity != .affirmed || !edge.record.assertion.conditions.isEmpty
          context.stroke(path, with: .color(.secondary), style: StrokeStyle(lineWidth: 1.3, dash: qualified ? [4, 3] : []))
        }
      }.accessibilityHidden(true)
      ForEach(nodes) { node in
        if let position = points[node.reference] {
          Button { select(node.reference) } label: {
            VStack(spacing: 2) {
              Image(systemName: node.reference == focus ? "circle.inset.filled" : "circle.fill")
                .foregroundStyle(Color.accentColor)
              Text(node.title).font(.caption2).lineLimit(1).frame(maxWidth: 82)
            }
            .padding(5)
            .frame(minWidth: 44, minHeight: 44)
            .background(.regularMaterial, in: Capsule())
          }
          .buttonStyle(.plain)
          .position(position)
          .accessibilityLabel(node.title + " 주변 연결 보기")
          .help(node.title)
        }
      }
    }
    .frame(height: 290)
  }

  private func positions(center: CGPoint, radius: CGFloat) -> [WikiKnowledgeNodeReference: CGPoint] {
    let around = nodes.filter { $0.reference != focus }
    var result: [WikiKnowledgeNodeReference: CGPoint] = [:]
    if let focus { result[focus] = center }
    for (index, node) in around.enumerated() {
      let angle = Double(index) * 2 * .pi / Double(around.count) - .pi / 2
      result[node.reference] = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }
    return result
  }
}

import FolioKnowledgeApple
import SwiftUI

/// The same authored wording, facets and original locations in search and browsing.
/// Interpretation remains explicit; callers supply navigation, never a second writer.
struct FolioKnowledgeAssertionRow: View {
  let assertion: WikiKnowledgeAssertion
  let onOpen: (WikiKnowledgeEvidence) -> Void
  var onEdit: (() -> Void)? = nil
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top) {
        Text(verbatim: assertion.statement.text).font(.headline).textSelection(.enabled)
        Spacer(minLength: 8)
        if let onEdit {
          Button(action: onEdit) {
            Image(systemName: "pencil").frame(width: 44, height: 44).contentShape(.rect)
          }.accessibilityLabel("수정")
            .accessibilityIdentifier("assertion-edit-" + assertion.id)
        }
      }
      if assertion.revises != nil { Label("이전 판단 정정", systemImage: "arrow.triangle.2.circlepath").font(.caption) }
      if let origin = assertion.provenance, origin.origin == .modelProposal {
        Text("모델 제안에서 시작 · " + (origin.providerID ?? "")).font(.caption).foregroundStyle(.secondary)
      } else if assertion.statement.origin == .interpretation {
        Label("작성한 해석", systemImage: "pencil").font(.caption).foregroundStyle(.secondary)
          .accessibilityElement(children: .combine).accessibilityLabel("작성한 해석")
          .accessibilityIdentifier("assertion-origin-interpretation")
      }
      if assertion.polarity != .unspecified {
        Text(assertion.polarity == .negated ? "부정 · 직접 지정" : "긍정 · 직접 지정")
          .font(.caption).foregroundStyle(.secondary)
      }
      ForEach(Array(assertion.conditions.enumerated()), id: \.offset) { item in
        facet("조건", item.element, assertion: assertion)
      }
      if let value = assertion.value { facet("값", value, assertion: assertion) }
      if let unit = assertion.unit { facet("단위", unit, assertion: assertion) }
      if let edition = assertion.edition { facet("판본", edition, assertion: assertion) }
      if let source = try? assertion.sourceEvidence(for: assertion.statement).first {
        sourceButton(source)
      }
      DisclosureGroup("원문 근거") {
        ForEach(assertion.evidence, id: \.evidence.id) { item in
          VStack(alignment: .leading, spacing: 6) {
            Text(roleLabel(item.role)).font(.caption).foregroundStyle(.secondary)
            sourceButton(item.evidence)
            Text(verbatim: item.evidence.text).textSelection(.enabled)
          }.padding(.vertical, 6)
        }
      }.font(.callout)
      Divider()
    }
    .accessibilityElement(children: .contain)
  }
  private func facet(_ label: String, _ field: WikiKnowledgeAssertionText, assertion: WikiKnowledgeAssertion) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: field.text).textSelection(.enabled)
        if field.origin == .interpretation {
          Label("작성한 해석", systemImage: "pencil").font(.caption).foregroundStyle(.secondary)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      if let source = try? assertion.sourceEvidence(for: field).first {
        Button { onOpen(source) } label: {
          Image(systemName: "arrow.up.right").frame(width: 44, height: 44).contentShape(.rect)
        }.accessibilityLabel(label + " 원문 열기")
      }
    }
  }
  private func sourceButton(_ evidence: WikiKnowledgeEvidence) -> some View {
    Button { onOpen(evidence) } label: {
      Text(evidence.source.title + " · " + evidence.displayLocation)
        .frame(minHeight: 44).contentShape(.rect)
    }.font(.callout).accessibilityHint("원문 위치를 엽니다.")
      .accessibilityIdentifier("assertion-source-" + evidence.id)
  }
  private func roleLabel(_ role: WikiKnowledgeAssertionEvidence.Role) -> String {
    switch role { case .support: "지지 근거"; case .context: "주변 문맥"; case .refute: "반박 근거" }
  }
}

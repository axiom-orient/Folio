import FolioOntology
import FolioKnowledge
@testable import FolioKnowledgeApple
import FolioOCR
import CoreGraphics
import os
import Foundation
import Testing

@Suite struct KnowledgeSuggestionsTests {
  @Test func widerModelBatchesKeepTheirByteLimitAndResumeWithinASection() async throws {
    let fixture = try KnowledgeFixture()
    defer { fixture.remove() }
    let original = "---\nid: dense\n---\n# 학습\n" + String(repeating: "어휘 학습 형태를 확인합니다. ", count: 190)
    try fixture.write(original, path: "notes/dense.md")
    let source = try #require(try await fixture.workspace.knowledgeSuggestionSources(documentID: "dense").first)
    let expected = try await fixture.workspace.knowledgeBlocks(for: source).evidence.map(\.text)
    let provider = WideSuggestionProvider()

    let first = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: provider, maximumBatches: 1)
    #expect(!first.finished && first.processedSections == 0)
    let checkpoint = try await fixture.workspace.knowledgeSuggestionReview(for: source)
    #expect(checkpoint.candidates.map(\.id) == first.candidates.map(\.id))
    let completed = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: provider)
    #expect(completed.finished && !completed.incomplete)
    let batches = provider.calls.withLock { $0 }
    #expect(batches.flatMap { $0 } == expected)
    #expect(try #require(batches.first).count > 2)
    #expect(batches.allSatisfy { $0.count <= 12 && $0.reduce(0) { $0 + $1.utf8.count } <= 4800 })
    #expect(completed.candidates.count == expected.count)
    #expect(try await fixture.workspace.readKnowledgeEvidence(completed.candidates.map(\.evidence))
      == completed.candidates.map(\.evidence.text))
  }

  @Test func preClaimCheckpointRescansWithoutLosingDecisions() async throws {
    let fixture = try KnowledgeFixture()
    defer { fixture.remove() }
    try fixture.write("---\nid: original\n---\n# 학습\n간격 반복은 반복 학습의 한 방식이다.\n",
      path: "notes/original.md")
    let source = try #require(try await fixture.workspace.knowledgeSuggestionSources(documentID: "original").first)
    let first = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: StudyProvider())
    let candidate = try #require(first.candidates.first)
    _ = try await fixture.workspace.reviewKnowledgeSuggestion(candidate.id, source: source, decision: .reject)
    var (legacy, previous) = try await fixture.workspace.suggestionRun(source)
    legacy.version = 1
    try await fixture.workspace.storeSuggestionRun(legacy, source: source, previous: previous)

    let checkpoint = try await fixture.workspace.knowledgeSuggestionReview(for: source)
    #expect(!checkpoint.finished && checkpoint.processedSections == 0)
    let completed = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: StudyProvider())
    #expect(completed.finished && completed.processedSections == 1)
    #expect(completed.candidates.count == first.candidates.count)
    #expect(completed.candidates.first { $0.id == candidate.id }?.state == .rejected)
    #expect(try await fixture.workspace.knowledgeSuggestionReview(for: source).finished)
  }

  @Test func reviewLinksAnExistingConceptAndPublishesOnlyAnAcceptedRelation() async throws {
    let fixture = try KnowledgeFixture()
    defer { fixture.remove() }
    let original = "---\nid: original\n---\n# Study\n간격 반복은 반복 학습의 한 방식이다.\n"
    try fixture.write(original, path: "notes/original.md")
    let definition = WikiKnowledgeAssertionText(text: "내가 적은 정의", citations: [], origin: .unquoted)
    let existing = WikiKnowledgeConcept(id: "learning", domain: "교육", labels: [.init(language: "ko", preferred: "반복 학습", aliases: ["누적 연습"])],
      mentions: [], nodeKind: .class, definition: definition, provenance: .init(origin: .userAuthored))
    let prepared = try await fixture.workspace.prepareKnowledgeConcept(existing, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeConcept(prepared)

    let context = try await fixture.workspace.knowledgeContext("누적 연습")
    #expect(context.concept == existing && context.claims.isEmpty)
    let sources = try await fixture.workspace.knowledgeSuggestionSources(documentID: "original")
    let source = try #require(sources.first)
    let results = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: StudyProvider())
    let subject = try #require(results.candidates.first { $0.concept?.name == "간격 반복" })
    let object = try #require(results.candidates.first { $0.concept?.name == "반복 학습" })
    let relation = try #require(results.candidates.first { $0.relation != nil })
    #expect(results.candidates.count == 3)
    #expect(try await fixture.workspace.readKnowledgeEvidence(subject.evidence) == "간격 반복")
    #expect(try await fixture.workspace.knowledgeMapPage().connections.isEmpty)
    #expect(try String(contentsOf: fixture.root.appendingPathComponent("notes/original.md"), encoding: .utf8) == original)

    let found = try await fixture.workspace.readKnowledgeConcept(id: "learning")
    _ = try await fixture.workspace.reviewKnowledgeSuggestion(object.id, source: source,
      decision: .linkConcept(id: found.concept.id, revision: found.revision, as: .mention))
    let after = try await fixture.workspace.readKnowledgeConcept(id: "learning").concept
    #expect(after.labels == existing.labels)
    #expect(after.definition == definition)
    #expect(after.provenance == existing.provenance)
    #expect(after.mentions.first?.proposalProvenance?.origin == .modelProposal)

    let saved = try await fixture.workspace.reviewKnowledgeSuggestion(subject.id, source: source,
      decision: .createConcept(name: "간격 반복", kind: .class, domain: "교육"))
    let subjectID = try #require(saved.candidates.first { $0.id == subject.id }?.recordID)
    let predicate = try #require(relation.relation?.predicate)
    let reviewed = try await [
      subjectID: fixture.workspace.readKnowledgeConcept(id: subjectID).revision,
      "learning": fixture.workspace.readKnowledgeConcept(id: "learning").revision
    ]
    await #expect(throws: WikiError.changedSource) {
      try await fixture.workspace.reviewKnowledgeSuggestion(relation.id, source: source,
        decision: .acceptRelation(predicate: predicate, endpointRevisions: [:]))
    }
    let accepted = try await fixture.workspace.reviewKnowledgeSuggestion(relation.id, source: source,
      decision: .acceptRelation(predicate: predicate, endpointRevisions: reviewed))
    let claimID = try #require(accepted.candidates.first { $0.id == relation.id }?.recordID)
    let repeated = try await fixture.workspace.reviewKnowledgeSuggestion(relation.id, source: source,
      decision: .acceptRelation(predicate: predicate, endpointRevisions: reviewed))
    #expect(repeated.candidates.first { $0.id == relation.id }?.recordID == claimID)

    let graph = try await fixture.workspace.knowledgeMapPage(focus: .init(kind: .concept, recordID: subjectID))
    #expect(graph.connections.map(\.id) == [claimID])
    #expect(graph.connections[0].object.recordID == "learning")
    let claim = graph.connections[0].record.assertion
    #expect(claim.provenance?.origin == .modelProposal)
    #expect(try await fixture.workspace.readKnowledgeEvidence(claim.allEvidence[0]) == relation.evidence.text)
    let relationDetail = try await fixture.workspace.knowledgeGraphRelations(node: .init(kind: .assertion, recordID: claimID))
    #expect(Set(relationDetail.inventory.concepts.map(\.concept.id)) == Set([subjectID, "learning"]))
    #expect(relationDetail.result.relations.isEmpty)

    try fixture.write(original + "정정\n", path: "notes/original.md")
    let stale = try await fixture.workspace.knowledgeMapPage()
    #expect(stale.connections.isEmpty)
    await #expect(throws: WikiError.changedSource) { try await fixture.workspace.knowledgeSuggestionReview(for: source) }
  }

  @Test func reviewingANewLocationArchivesOnlyTheSupersededOriginal() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let workspace = fixture.workspace
    func propose(_ id: String, _ heading: String) async throws -> WikiKnowledgeSuggestion {
      try fixture.write("---\nid: \(id)\n---\n# \(heading)\n간격 반복은 반복 학습의 한 방식이다.\n", path: "notes/\(id).md")
      let source = try #require(try await workspace.knowledgeSuggestionSources(documentID: id).first)
      let result = try await workspace.generateKnowledgeSuggestions(for: source, provider: StudyProvider())
      return try #require(result.candidates.first { $0.concept?.name == "간격 반복" })
    }
    let old = try await propose("study", "이전")
    let saved = try await workspace.reviewKnowledgeSuggestion(old.id, source: old.evidence.source,
      decision: .createConcept(name: "간격 반복", kind: .concept, domain: "학습"))
    let id = try #require(saved.candidates.first { $0.id == old.id }?.recordID)
    let first = try await workspace.readKnowledgeConcept(id: id)
    let independent = try await propose("other", "별도 근거")
    _ = try await workspace.reviewKnowledgeSuggestion(independent.id, source: independent.evidence.source,
      decision: .linkConcept(id: id, revision: first.revision, as: .mention))
    let current = try await workspace.readKnowledgeConcept(id: id)
    let fresh = try await propose("study", "변경")
    await #expect(throws: WikiError.changedSource) {
      try await workspace.reviewKnowledgeSuggestion(fresh.id, source: fresh.evidence.source,
        decision: .linkConcept(id: id, revision: current.revision, as: .reference))
    }
    await #expect(throws: WikiError.changedSource) {
      try await workspace.reviewKnowledgeSuggestion(fresh.id, source: fresh.evidence.source,
        decision: .linkConcept(id: id, revision: first.revision, as: .mention))
    }
    _ = try await workspace.reviewKnowledgeSuggestion(fresh.id, source: fresh.evidence.source,
      decision: .linkConcept(id: id, revision: current.revision, as: .mention))
    let updated = try await workspace.readKnowledgeConcept(id: id)
    #expect(updated.concept.mentions.map(\.evidence) == [independent.evidence, fresh.evidence])
    let history = try #require(updated.record.fields["supersededMentions"])
    let previous = try JSONDecoder().decode([WikiKnowledgeConceptMention].self, from: history.encoded())
    #expect(previous == first.concept.mentions)
    await workspace.close()
  }

  @Test func verbatimClaimRequiresReviewedConceptAndPreservesConditions() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    let workspace = fixture.workspace
    let provider = ClaimProvider()
    try fixture.write("---\nid: note\n---\n# 관찰\n\(provider.quote)\n", path: "notes/note.md")
    try fixture.write("---\nid: other\n---\n# 다른 노트\n", path: "notes/other.md")
    let overview = try await workspace.analyzeKnowledgeLibrary(provider: provider)
    #expect(overview.entries.count == 2 && overview.entries.allSatisfy(\.finished))
    let source = try #require(overview.entries.first?.source)
    #expect(source.documentID == "note")
    let review = try await workspace.knowledgeSuggestionReview(for: source)
    let item = try #require(review.candidates.first { $0.claim != nil })
    #expect(review.candidates.filter { $0.claim != nil }.count == 1)
    let subject = try #require(item.claim?.subject)
    let linked = try await workspace.reviewKnowledgeSuggestion(subject, source: source,
      decision: .createConcept(name: "인출 연습", kind: .concept, domain: "학습"))
    let id = try #require(linked.candidates.first { $0.id == subject }?.recordID)
    let revision = try await workspace.readKnowledgeConcept(id: id).revision
    await #expect(throws: WikiError.changedSource) {
      try await workspace.reviewKnowledgeSuggestion(item.id, source: source,
        decision: .acceptClaim(conceptID: id, revision: "old"))
    }
    #expect(try await workspace.knowledgeContext("인출 연습").claims.isEmpty)
    let decision = WikiKnowledgeSuggestionDecision.acceptClaim(conceptID: id, revision: revision)
    _ = try await workspace.reviewKnowledgeSuggestion(item.id, source: source, decision: decision)
    _ = try await workspace.reviewKnowledgeSuggestion(item.id, source: source, decision: decision)
    let context = try await workspace.knowledgeContext("인출 연습")
    #expect(context.claims.count == 1 && context.relations.isEmpty)
    let claim = try #require(context.claims.first)
    #expect(claim.statement.text == provider.quote && claim.statement.origin == .quoted)
    #expect(claim.polarity == .negated && claim.conditions.map(\.text) == ["피곤할 때"])
    #expect(claim.allEvidence == [item.evidence] && claim.provenance?.providerID == provider.identifier)
    let resumed = try await workspace.analyzeKnowledgeLibrary(provider: provider)
    #expect(resumed.entries.count == 2 && resumed.entries.first?.pending == 1)
  }

  @Test func sourceAliasPrioritizesAndReusesAnExistingPersonalPredicate() async throws {
    let fixture = try KnowledgeFixture(); defer { fixture.remove() }
    try fixture.write("---\nid: study\n---\n# Study\n간격 반복은 반복 학습의 한 방식이다.\n", path: "notes/study.md")
    let custom = (1...5).map { index in
      PredicateDefinition(id: "urn:study:\(index)", label: "방식 \(index)",
        aliases: index == 5 ? ["한 방식이다"] : [], definition: "정의 \(index)", subjectKinds: [.concept], objectKinds: [.class])
    }
    let profile = OntologyProfile(predicates: OntologyProfile.personal.predicates + custom)
    let plan = try await fixture.workspace.prepareKnowledgeProfile(profile, expectedRevision: nil, operationID: UUID())
    _ = try await fixture.workspace.executeKnowledgeProfile(plan)
    let source = try #require(try await fixture.workspace.knowledgeSuggestionSources(documentID: "study").first)
    let review = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: StudyProvider(useAlias: true))
    #expect(review.candidates.compactMap { $0.relation?.predicate.id } == ["urn:study:5"])
  }

  @Test func pdfSourceUsesTheSelectedAttachmentAndRetainsExactEvidenceAfterReopen() async throws {
    let fixture = try KnowledgeFixture()
    defer { fixture.remove() }
    try makePhysicsPDF().write(to: fixture.root.appendingPathComponent("attachments/scan.pdf"))
    try fixture.write("invalid pdf", path: "attachments/unrelated.pdf")
    try fixture.write("---\nid: pdf\n---\n# PDF\n[PDF](../attachments/scan.pdf)\n", path: "notes/pdf.md")
    try fixture.write("---\nid: other\n---\n# Other\n[Other](../attachments/unrelated.pdf)\n", path: "notes/other.md")
    let sources = try await fixture.workspace.knowledgeSuggestionSources(documentID: "pdf")
    let source = try #require(sources.first { $0.kind == .pdf })
    #expect(source.relativePath == "attachments/scan.pdf")

    let batch = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: LiteralProvider(), maximumBatches: 1)
    let state = fixture.base.appendingPathComponent("State")
    let reopened = try WikiWorkspace(root: fixture.root, localStateDirectory: state)
    let stored = try await reopened.knowledgeSuggestionReview(for: source)
    #expect(stored.candidates.map(\.id) == batch.candidates.map(\.id))
    #expect(stored.totalSections > 0)
    #expect(!stored.candidates.isEmpty)
    for candidate in stored.candidates {
      #expect(try await reopened.readKnowledgeEvidence(candidate.evidence) == candidate.evidence.text)
      #expect(try await reopened.previewKnowledgePDF(candidate.evidence).pageIndex == 0)
    }
  }

  @Test func firstStateDirectoryCreationThroughAnAliasKeepsItsCheckpointOnReopen() async throws {
    let fixture = try KnowledgeFixture()
    defer { fixture.remove() }
    try fixture.write("---\nid: original\n---\n# Study\n간격 반복은 반복 학습의 한 방식이다.\n", path: "notes/original.md")
    let stateParent = fixture.base.appendingPathComponent("real-state")
    let alias = fixture.base.appendingPathComponent("state-alias")
    try FileManager.default.createDirectory(at: stateParent, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: stateParent)
    let state = alias.appendingPathComponent("new-workspace")
    let first = try WikiWorkspace(root: fixture.root, localStateDirectory: state)
    let sources = try await first.knowledgeSuggestionSources(documentID: "original")
    let source = try #require(sources.first)
    let saved = try await first.generateKnowledgeSuggestions(for: source, provider: StudyProvider())
    await first.close()

    let reopened = try WikiWorkspace(root: fixture.root, localStateDirectory: state)
    let reopenedSources = try await reopened.knowledgeSuggestionSources(documentID: "original")
    #expect(reopenedSources.first?.scopeID == source.scopeID)
    let check = try await reopened.knowledgeSuggestionReview(for: source)
    #expect(check.candidates.map(\.id) == saved.candidates.map(\.id))
    let original = try #require(check.candidates.first?.evidence)
    #expect(try await reopened.readKnowledgeEvidence(original) == original.text)
  }

  @Test func scannedSuggestionsReuseEachPageAndCheckModelBeforeOCR() async throws {
    let ocr = SuggestionTestOCR()
    let fixture = try KnowledgeFixture(pdfOCRProvider: ocr)
    defer { fixture.remove() }
    let url = try #require(Bundle.module.url(forResource: "OfflineOCRCorpus", withExtension: "pdf", subdirectory: "Fixtures"))
    try Data(contentsOf: url).write(to: fixture.root.appendingPathComponent("attachments/corpus.pdf"))
    try fixture.write("---\nid: scan\n---\n# 원문\n[PDF](../attachments/corpus.pdf)\n", path: "notes/scan.md")
    let selected = try await fixture.workspace.knowledgeSuggestionSources(documentID: "scan")
    let source = try #require(selected.first { $0.kind == .pdf })

    await #expect(throws: WikiError.unavailable("QA model unavailable")) {
      try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: UnavailableSuggestionProvider())
    }
    #expect(ocr.calls == 0)

    let whole = try await fixture.workspace.knowledgeBlocks(for: source)
    let allPageCalls = ocr.calls
    #expect(allPageCalls > 0 && whole.evidence.count > 2)
    let result = try await fixture.workspace.generateKnowledgeSuggestions(for: source, provider: ScanSuggestionProvider())
    #expect(result.finished && !result.incomplete)
    #expect(ocr.calls - allPageCalls == allPageCalls, "One actual OCR pass per page, even with several batches and exact quotes")
    let candidate = try #require(result.candidates.first)
    #expect(candidate.evidence.text == "한국어 근거를 확인합니다")
    #expect(try await fixture.workspace.readKnowledgeEvidence(candidate.evidence) == candidate.evidence.text)
    #expect(try await fixture.workspace.previewKnowledgePDF(candidate.evidence).usesOCR)
  }

  private struct UnavailableSuggestionProvider: WikiKnowledgeSuggestionProvider {
    let identifier = "fixture-unavailable"
    func checkAvailability() throws { throw WikiError.unavailable("QA model unavailable") }
    func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
      Issue.record("An unavailable model must not receive source content.")
      return .init(concepts: [], relations: [])
    }
  }

  private final class WideSuggestionProvider: WikiKnowledgeSuggestionProvider {
    let identifier = "fixture-wide-suggestion-batches"
    let maximumBlocksPerRequest = 12
    let calls = OSAllocatedUnfairLock<[[String]]>(initialState: [])

    func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
      calls.withLock { $0.append(input.blocks.map(\.text)) }
      return .init(concepts: input.blocks.map {
        .init(key: $0.key, name: "어휘", kind: .concept, block: $0.key,
          quote: $0.text.trimmingCharacters(in: .whitespacesAndNewlines))
      }, relations: [])
    }
  }

  private final class SuggestionTestOCR: WikiPDFOCRProvider {
    private let underlying = FolioPaddleOCR()
    private let count = OSAllocatedUnfairLock(initialState: 0)
    var identifier: String { underlying.identifier }
    var calls: Int { count.withLock { $0 } }
    func recognize(_ image: CGImage) throws -> [WikiPDFOCRObservation] {
      count.withLock { $0 += 1 }
      return try underlying.recognize(image)
    }
  }

  private struct ScanSuggestionProvider: WikiKnowledgeSuggestionProvider {
    let identifier = "fixture-scan-span"
    func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
      let quote = "한국어 근거를 확인합니다"
      guard let block = input.blocks.first(where: { $0.text.contains(quote) }) else {
        return .init(concepts: [], relations: [])
      }
      return .init(concepts: [.init(key: 0, name: "근거", kind: .concept, block: block.key, quote: quote)], relations: [])
    }
  }

  private struct ClaimProvider: WikiKnowledgeSuggestionProvider {
    let identifier = "fixture-claim"
    let quote = "피곤할 때 인출 연습은 효과가 없었다."
    func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
      guard let block = input.blocks.first(where: { $0.text.contains(quote) }) else {
        return .init(concepts: [], relations: [])
      }
      return .init(concepts: [
        .init(key: 1, name: "인출 연습", kind: .concept, block: block.key, quote: "인출 연습",
          claim: .init(quote: quote, polarity: .negated, conditions: ["피곤할 때"])),
        .init(key: 2, name: "효과", kind: .concept, block: block.key, quote: "효과",
          claim: .init(quote: quote, conditions: ["다음 날"])),
      ], relations: [])
    }
  }

  private struct StudyProvider: WikiKnowledgeSuggestionProvider {
    var useAlias = false
    let identifier = "fixture"
    func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
      guard let block = input.blocks.first(where: { $0.text.contains("간격 반복") }) else {
        return .init(concepts: [], relations: [])
      }
      if useAlias {
        #expect(input.predicates.contains { $0.id == "urn:study:5" })
        #expect(!input.predicates.contains { $0.subjectKinds == [.assertion] })
      }
      return .init(concepts: [
        .init(key: 1, name: "간격 반복", kind: .concept, block: block.key, quote: "간격 반복"),
        .init(key: 2, name: "반복 학습", kind: .class, block: block.key, quote: "반복 학습"),
        .init(key: 3, name: "가짜", kind: .class, block: block.key, quote: "가짜")
      ], relations: [
        .init(subject: 1, object: 2, predicate: useAlias ? "한 방식이다" : "subclassOf",
          polarity: .affirmed, block: block.key, quote: "간격 반복은 반복 학습의 한 방식이다."),
        .init(subject: 1, object: 3, predicate: "urn:folio:predicate:subclassOf",
          polarity: .affirmed, block: block.key, quote: "간격 반복은 반복 학습의 한 방식이다.")
      ])
    }
  }

  private struct LiteralProvider: WikiKnowledgeSuggestionProvider {
    let identifier = "fixture-literal"
    func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput {
      guard let block = input.blocks.first,
        let line = block.text.split(whereSeparator: \.isNewline).first(where: { $0.count > 6 }),
        let word = line.split(whereSeparator: \.isWhitespace).first else { return .init(concepts: [], relations: []) }
      return .init(concepts: [.init(key: 1, name: String(word), kind: .concept, block: block.key, quote: String(line))], relations: [])
    }
  }
}

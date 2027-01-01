import FolioOntology
#if os(macOS)
import CoreGraphics
import CoreText
import Foundation
import FolioKnowledge
import FolioCore
@testable import FolioKnowledgeApple
import PDFKit
import Testing
@testable import FolioUI

@Suite @MainActor struct KnowledgeNoteTests {
@Test func editorAdmissionUsesOneWindowOneRevisionAndAnObservedInputControl() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  let original = Data("---\nid: test\n---\n# 운동\n\n실내 수영장\n".utf8)
  let file = fixture.root.appending(path: "notes/test.md")
  do {
    try original.write(to: file)
    await model.refresh()
    let window = WikiWindowState()
    await model.attach(window)
    window.selectedDocumentID = "test"
    await model.loadSelection(window)
    let target = try #require(model.editorSelection(in: window))
    var effects = 0
    #expect(await model.openEditor(target, in: WikiWindowState()) { effects += 1; return true } == .blocked)
    #expect(await model.openEditor(target, in: window) { false } == .blocked)
    #expect(!window.isEditing && effects == 0)
    let key = ObjectIdentifier(window)
    #expect(await model.openEditor(target, in: window) {
      effects += 1
      window.observeEditor(key, documentID: "test") { true }
      return true
    } == .opened)
    #expect(await model.openEditor(target, in: window) { effects += 1; return true } == .alreadyOpen)
    #expect(effects == 1)
    window.observeEditor(ObjectIdentifier(model), documentID: "test") { true }
    #expect(!window.confirmsEditor("test"))
    window.forgetEditor(ObjectIdentifier(model))
    window.forgetEditor(key)
    #expect(!window.confirmsEditor("test"))
    #expect(try Data(contentsOf: file) == original)
    window.selectedDocumentID = nil
    window.selectedDocumentID = "test"
    let new = try #require(model.editorSelection(in: window))
    #expect(new.binding != target.binding)
    #expect(await model.openEditor(target, in: window) { effects += 1; return true } == .blocked)
    #expect(await model.openEditor(new, in: window) {
      window.selectedDocumentID = nil
      return true
    } == .unconfirmed)
    #expect(!window.isEditing && effects == 1)
    window.selectedDocumentID = "test"
    let checked = try #require(model.editorSelection(in: window))
    try Data("---\nid: test\n---\n# 변경\n".utf8).write(to: file, options: .atomic)
    #expect(await model.openEditor(checked, in: window) { effects += 1; return true } == .blocked)
    #expect(!window.isEditing && effects == 1)
    model.editText("미저장", documentID: "test", generation: model.editorGeneration)
    #expect(model.editorSelection(in: window) == nil)
    #expect(model.drafts["test"]?.text == "미저장")
    await model.detach(window)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func readingAClaimSuppliesTheOriginalAndNeverTheInterpretation() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let file = fixture.root.appending(path: "notes/pool.md")
    let raw = "---\nid: pool\n---\n# 수영장\n방문은 오후 두 시부터 허용한다.\n"
    try Data(raw.utf8).write(to: file)
    await model.refresh()
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.documentID == "pool" })
    let evidence = try #require(try await workspace.knowledgeBlocks(for: source).evidence.first { $0.text.contains("오후") })
    let claim = WikiKnowledgeAssertion(id: "rule",
      statement: .init(text: "오전 입장 불가", citations: [.init(evidenceID: evidence.id, quote: evidence.text)], origin: .interpretation),
      evidence: [.init(evidence: evidence)])
    let plan = try await workspace.prepareKnowledgeAssertion(claim, operationID: UUID())
    _ = try await workspace.executeKnowledgeAssertion(plan)
    let query = WikiKnowledgeQuery(workspace: workspace)
    let result = try await query.lookup("오전 입장 불가")
    #expect(result.assertions?.records.map(\.assertion.id) == ["rule"])
    #expect(result.answer.evidence.isEmpty)
    #expect(result.readingCandidates == [evidence])
    #expect(try await workspace.readKnowledgeEvidence(evidence) == evidence.text)
    try Data(raw.replacingOccurrences(of: "오후", with: "새벽").utf8).write(to: file, options: .atomic)
    #expect(try await query.lookup("오전 입장 불가").readingCandidates.isEmpty)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func appRelationPreflightPreservesSourceAndCustomPredicateWording() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    for id in ["a", "b"] {
      #expect(await model.savePersonalKnowledgeConcept(id: id, name: id, aliases: [], domain: "", definition: "", nodeKind: .concept))
    }
    let workspace = try #require(model.workspace)
    let a = try await workspace.readKnowledgeConcept(id: "a"), b = try await workspace.readKnowledgeConcept(id: "b")
    let first = RecordReference(kind: .concept, recordID: "a")
    let second = RecordReference(kind: .concept, recordID: "b")
    #expect(!(await model.saveKnowledgeBinaryRelation(id: "invalid", subject: first,
      predicateID: "urn:folio:predicate:broader", object: first,
      expectedConceptRevisions: ["a": a.revision], schemaRevision: nil)))
    #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("_ontology.md").path))
    #expect(try model.draftStore.knowledgeSubmission(for: "profile:invalid") == nil)
    #expect(try await workspace.readKnowledgeProfile().profile == nil)

    let predicate = PredicateDefinition(id: "urn:folio:predicate:uses-method", label: "방법으로 사용한다",
      definition: "이 작업에서 사용하는 개인 방법을 연결한다.", subjectKinds: [.concept], objectKinds: [.concept])
    let endpoints = ["a": a.revision, "b": b.revision]
    #expect(await model.saveKnowledgeBinaryRelation(id: "custom", subject: first,
      predicateID: predicate.id, object: second, expectedConceptRevisions: endpoints,
      schemaRevision: nil, predicateDefinition: predicate))
    let saved = try await workspace.readKnowledgeAssertion(id: "custom")
    let schema = try await workspace.readKnowledgeProfile()
    #expect(await model.saveKnowledgeBinaryRelation(id: "custom", subject: first,
      predicateID: predicate.id, object: second, expectedConceptRevisions: endpoints,
      schemaRevision: schema.revision, conditions: ["개인 작업에서"], expectedRevision: saved.revision))
    #expect(try await workspace.readKnowledgeAssertion(id: "custom").assertion.statement.text == predicate.label)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func appCommandLeaseIsRevokedAndDrainedBeforeClosingSourceAccess() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  let lease = try model.commandSource(defaultCloudContainerIdentifier: "iCloud.com.axient.Folio")
  let sdk = FolioSession(configuration: try .init(stateDirectory: fixture.base.appendingPathComponent("CommandState"),
    namespace: "folio.command.lifetime.tests", sourceAccess: lease.access))
  try await sdk.openWorkspace(at: lease.root, location: lease.location)
  let probe = CommandLifetimeProbe {
    #expect(model.workspace != nil)
    await #expect(throws: FolioError.accountUnavailable) { try await sdk.readKnowledgeProfile() }
    try? await sdk.close()
  }
  model.commandLifetime = probe
  model.revokeCommandAccess()
  #expect(model.hasOpenWorkspace && probe.revoked)
  await #expect(throws: FolioError.accountUnavailable) { try await sdk.readKnowledgeProfile() }
  await model.close()
  #expect(probe.revoked && probe.drained)
  #expect(model.workspace == nil)
}

@Test func pdfImportRetryUsesCopiedOriginalAndCompletedLink() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let filename = "book: #1(100%).pdf"
    let incoming = fixture.base.appending(path: filename)
    let bytes = try fixture.pdf("Source evidence must keep the original.")
    try bytes.write(to: incoming)
    let target = try #require(model.receivedFileTarget)
    // Model a completed source write followed by interrupted presentation.
    #expect(!(await model.fileIntake.capture(incoming, expectedTarget: target, didLink: { _, _ in false })))
    #expect(model.fileIntake.hasPendingCapture(incoming))
    try FileManager.default.removeItem(at: incoming)
    let window = WikiWindowState()
    let changedStaging = fixture.base.appending(path: "missing-staging").appending(path: filename)
    let imported = await model.importSource(changedStaging, in: window, expectedTarget: target, sourceIdentity: incoming)
    #expect(imported, Comment(rawValue: model.message ?? "PDF retry failed"))
    #expect(!model.fileIntake.hasPendingCapture(incoming))
    let attachments = try FileManager.default.contentsOfDirectory(at: fixture.root.appending(path: "attachments"), includingPropertiesForKeys: nil)
    #expect(attachments.count == 1)
    let attachment = try #require(attachments.first)
    #expect(try Data(contentsOf: attachment) == bytes)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: "notes").path).count == 1)
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.kind == .pdf })
    #expect(source.relativePath == "attachments/" + attachment.lastPathComponent)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func knowledgeSaveRechecksSourcesAndObservesPendingPublicationWithoutDuplicating() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let incoming = fixture.base.appending(path: "book.md")
    let original = Data("# 한국어 원문\n\n광합성은 빛 에너지를 화학 에너지로 바꾼다.\n".utf8)
    try original.write(to: incoming)
    let window = WikiWindowState()
    #expect(await model.importSource(incoming, in: window))
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.kind == .markdown })
    let admittedOriginal = try await workspace.source(relativePath: source.relativePath)
    let evidence = try #require(try await workspace.knowledgeBlocks(for: source).evidence.first { $0.text.contains("광합성") })
    let answer = WikiKnowledgeAnswer(question: "광합성은 무엇인가? '원문'", evidence: [evidence],
      coverage: WikiKnowledgeCoverage(sourceCount: 1, blockCount: 1, unreadablePages: 0, complete: true, semanticComplete: false), semanticUsed: false)
    #expect(await model.saveKnowledgeAnswer(answer, in: window))
    #expect(!window.isEditing)
    let note = try #require(model.snapshot?.documents.first { $0.id == window.selectedDocumentID })
    let saved = try await workspace.source(relativePath: note.relativePath)
    let savedText = String(decoding: saved, as: UTF8.self)
    #expect(try WikiMarkdownParser.isDerivedKnowledgeNote(bytes: saved))
    #expect(savedText.contains("folio_knowledge_provenance:") && savedText.contains("atomicSnapshot"))
    let body = try #require(savedText.range(of: "\n---\n\n")).upperBound
    #expect(!savedText[body...].contains(evidence.id))
    #expect(savedText[body...].contains("광합성") && savedText[body...].contains("행"))
    #expect(!savedText[body...].contains("## 질문"))
    let longQuery = String(repeating: "가", count: 160)
    let longAnswer = WikiKnowledgeAnswer(question: longQuery, evidence: [evidence], coverage: answer.coverage, semanticUsed: false)
    let longContent = try FolioKnowledgeNote.content(longAnswer, sourceCheckStartedAt: Date(), sourceCheckFinishedAt: Date())
    #expect(longContent.body.contains("## 검색 내용"))
    #expect(longContent.body.contains(longQuery))
    #expect(try await workspace.source(relativePath: source.relativePath) == admittedOriginal)
    #expect(try Data(contentsOf: incoming) == original)
    #expect(try await workspace.knowledgeInventory().sources.allSatisfy { $0.documentID != note.id })

    let sourceURL = fixture.root.appending(path: source.relativePath)
    try (admittedOriginal + Data("\n원문 변경\n".utf8)).write(to: sourceURL)
    #expect(!(await model.saveKnowledgeAnswer(answer, in: window)))
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: "notes").path).count == 2)

    // Retrying an already published historical note must observe its original
    // operation, even when the cited source changed after the first Save.
    let content = try FolioKnowledgeNote.content(answer, sourceCheckStartedAt: Date(), sourceCheckFinishedAt: Date())
    let id = UUID().uuidString.lowercased()
    let plan = try await workspace.prepareEdit(relativePath: "notes/" + id + ".md", expectedRevision: nil, range: nil,
      replacement: FolioInput.documentSource(id: id, title: content.title, body: content.body, additionalFrontmatter: content.frontmatter), operationID: UUID())
    let key = try FolioKnowledgeNote.identity(for: answer)
    let submitted = FolioSubmittedDocument(id: id, plan: plan, sourceRoot: workspace.root, requestIdentity: key)
    try model.draftStore.storeKnowledgeSubmission(submitted, for: key)
    _ = try await workspace.execute(plan)
    let receipts = await workspace.receiptDirectory
    try FileManager.default.removeItem(at: receipts.appending(path: plan.operationID.uuidString + ".json"))
    #expect(try await workspace.operationStatus(plan.operationID).state == .uncertain)
    await model.close()
    let reopened = try await fixture.reopen()
    do {
      #expect(try reopened.draftStore.knowledgeSubmission(for: key)?.operationID == plan.operationID)
      let nextWindow = WikiWindowState()
      let sameRequest = WikiKnowledgeAnswer(question: answer.question, evidence: answer.evidence,
        coverage: answer.coverage, semanticUsed: true)
      #expect(try FolioKnowledgeNote.identity(for: sameRequest) == key)
      #expect(await reopened.saveKnowledgeAnswer(sameRequest, in: nextWindow))
      #expect(nextWindow.selectedDocumentID == id && !nextWindow.isEditing)
      #expect(try reopened.draftStore.knowledgeSubmission(for: key) == nil)
      #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: "notes").path).count == 3)
      #expect(try Data(contentsOf: sourceURL) == admittedOriginal + Data("\n원문 변경\n".utf8))
    } catch { await reopened.close(); throw error }
    await reopened.close()
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func evidenceNoteCannotPublishWithoutDurableSubmissionOrReplaceAnUnknownAttempt() async throws {
  let f = try await KnowledgeNoteFixture(); defer { f.cleanup() }
  let model = f.model
  do {
    let workspace = try #require(model.workspace)
    let original = Data("---\nid: learned\n---\n# 복습\n인출 연습\n".utf8)
    try original.write(to: f.root.appending(path: "notes/learned.md"))
    let source = try #require(try await workspace.knowledgeInventory().sources.first)
    let quote = try #require(try await workspace.knowledgeBlocks(for: source).evidence.first)
    let answer = WikiKnowledgeAnswer(question: "복습", evidence: [quote],
      coverage: .init(sourceCount: 1, blockCount: 1, unreadablePages: 0, complete: true, semanticComplete: false),
      semanticUsed: false)
    let key = try FolioKnowledgeNote.identity(for: answer)
    let ledger = FolioDraftRepository(url: f.base.appending(path: "drafts.json")).knowledgeURL
    try FileManager.default.createDirectory(at: ledger, withIntermediateDirectories: false)
    let window = WikiWindowState()
    #expect(!(await model.saveKnowledgeAnswer(answer, in: window)))
    let notes = f.root.appending(path: "notes")
    #expect(try FileManager.default.contentsOfDirectory(atPath: notes.path) == ["learned.md"])
    try FileManager.default.removeItem(at: ledger)
    let plan = try await workspace.prepareEdit(relativePath: "notes/pending.md", expectedRevision: nil,
      range: nil, replacement: "---\nid: pending\n---\n# 검토\n", operationID: UUID())
    let attempt = FolioSubmittedDocument(id: "pending", plan: plan, sourceRoot: workspace.root, requestIdentity: key)
    try model.draftStore.storeKnowledgeSubmission(attempt, for: key)
    #expect(throws: WikiError.self) { try model.draftStore.removeKnowledgeSubmission(for: key, matching: UUID()) }
    try Data("다른 내용".utf8).write(to: f.root.appending(path: plan.relativePath))
    #expect(!(await model.saveKnowledgeAnswer(answer, in: window)))
    #expect(try model.draftStore.knowledgeSubmission(for: key)?.operationID == plan.operationID)
    #expect(try FileManager.default.contentsOfDirectory(atPath: notes.path).count == 2)
    #expect(try Data(contentsOf: f.root.appending(path: plan.relativePath)) == Data("다른 내용".utf8))
    #expect(try Data(contentsOf: notes.appending(path: "learned.md")) == original)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func knowledgeWriterRejectsPDFChangedAfterPreparingSave() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let incoming = fixture.base.appending(path: "book.pdf")
    try fixture.pdf("Evidence from the original book.").write(to: incoming)
    let imported = await model.importSource(incoming, in: WikiWindowState())
    #expect(imported, Comment(rawValue: model.message ?? "PDF import failed"))
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.kind == .pdf })
    let evidence = try #require(try await workspace.knowledgeBlocks(for: source).evidence.first)
    let id = UUID().uuidString.lowercased()
    let path = "notes/" + id + ".md"
    let operationID = UUID()
    let draft = FolioInput.documentSource(id: id, title: "근거 노트", body: evidence.text,
      additionalFrontmatter: "folio_knowledge_note: true\n")
    let plan = try await workspace.prepareEdit(relativePath: path, expectedRevision: nil, range: nil,
      replacement: draft, operationID: operationID)

    // The original attachment changes while its Markdown owner and the new
    // note's prepared plan remain identical.
    let replacement = try fixture.pdf("The book was replaced after checking the evidence.")
    let original = fixture.root.appending(path: source.relativePath)
    try replacement.write(to: original)
    await #expect(throws: WikiError.changedSource) { try await workspace.executeKnowledgeNote(plan, evidence: [evidence]) }
    #expect(try await workspace.operationStatus(operationID).state == .notObserved)
    #expect(!FileManager.default.fileExists(atPath: fixture.root.appending(path: path).path))
    #expect(try Data(contentsOf: original) == replacement)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func savedCitationOpensTheRecordedPDFPageAndRejectsAReplacement() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let incoming = fixture.base.appending(path: "Source: #2.pdf")
    let original = try fixture.pdf("Evidence on the second page.", firstPage: "Cover page.")
    try original.write(to: incoming)
    let window = WikiWindowState()
    #expect(await model.importSource(incoming, in: window))
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.kind == .pdf })
    let material = try await workspace.knowledgeBlocks(for: source)
    let evidence = try #require(material.evidence.first { $0.text.contains("second page") })
    let answer = WikiKnowledgeAnswer(question: "Which page contains the evidence?", evidence: [evidence],
      coverage: .init(sourceCount: 1, blockCount: 2, unreadablePages: 0, complete: true, semanticComplete: false),
      semanticUsed: false)
    #expect(await model.saveKnowledgeAnswer(answer, in: window))
    let note = try #require(model.snapshot?.documents.first { $0.id == window.selectedDocumentID })
    let link = try #require(note.declarations.first { $0.target.hasSuffix("#page=2") }?.target)
    #expect(link.contains("%3A"))
    await model.openMarkdownLink(link, from: note, in: window)
    let saved = try #require(window.savedCitation)
    guard case .pdf(let preview) = saved.content else { throw WikiError.invalidSource("Expected a saved PDF preview.") }
    #expect(preview.pageIndex == 1)
    #expect(preview.data == original)
    #expect(window.selectedDocumentID == note.id)
    window.savedCitation = nil

    let replacement = try fixture.pdf("A replacement without that quotation.", firstPage: "Cover page.")
    try replacement.write(to: fixture.root.appending(path: source.relativePath))
    await model.openMarkdownLink(link, from: note, in: window)
    #expect(window.savedCitation == nil)
    #expect(model.previewURL == nil)
    #expect(model.message?.contains("인용 위치") == true)
    #expect(window.selectedDocumentID == note.id)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func savedMarkdownCitationReopensItsVerifiedSectionAndRejectsSourceChanges() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let incoming = fixture.base.appending(path: "field notes.md")
    try Data("# 관찰 기록\n\n## 첫 구획\n\n도입부.\n\n## 둘째 구획\n\n목표는 환승 대기시간이다.\n".utf8).write(to: incoming)
    let window = WikiWindowState()
    #expect(await model.importSource(incoming, in: window))
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.kind == .markdown })
    let material = try await workspace.knowledgeBlocks(for: source)
    let evidence = try #require(material.evidence.first { $0.text.contains("환승 대기시간") })
    let reference = try #require(evidence.markdownReference)
    let answer = WikiKnowledgeAnswer(question: "무엇을 관찰했나요?", evidence: [evidence],
      coverage: .init(sourceCount: 1, blockCount: material.evidence.count, unreadablePages: 0, complete: true,
        semanticComplete: false), semanticUsed: false)
    #expect(await model.saveKnowledgeAnswer(answer, in: window))
    let note = try #require(model.snapshot?.documents.first { $0.id == window.selectedDocumentID })
    let link = try #require(note.declarations.first { $0.target.contains("#folio-quote=") }?.target)
    let legacyLink = String(link.prefix(while: { $0 != "#" }))

    for citation in [link, legacyLink] {
      await model.openMarkdownLink(citation, from: note, in: window)
      let saved = try #require(window.savedCitation)
      guard case .markdown(let preview, let sectionID, let location) = saved.content else {
        throw WikiError.invalidSource("Expected a saved Markdown preview.")
      }
      #expect(preview.revision == source.revision && preview.id == source.documentID)
      #expect(sectionID == reference.sectionID && location == evidence.displayLocation)
      #expect(window.selectedDocumentID == note.id)
      window.savedCitation = nil
    }

    let original = try await workspace.source(relativePath: source.relativePath)
    let replacement = original + Data("\n판본이 변경됨.\n".utf8)
    try replacement.write(to: fixture.root.appending(path: source.relativePath))
    await model.refresh()
    #expect(model.snapshot?.documents.first { $0.id == source.documentID }?.revision == SourceDigest.sha256(replacement))
    await model.openMarkdownLink(link, from: note, in: window)
    #expect(window.savedCitation == nil && window.selectedDocumentID == note.id)
    #expect(model.message?.contains("인용 위치") == true)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func savedPDFRegionLinksDistinguishTwoFormulasOnTheSamePage() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let incoming = fixture.base.appending(path: "Equations.pdf")
    let original = try fixture.pdf("F = mass * acceleration", nextLine: "P = energy / time")
    try original.write(to: incoming)
    let window = WikiWindowState()
    #expect(await model.importSource(incoming, in: window))
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.kind == .pdf })
    let material = try await workspace.knowledgeBlocks(for: source)
    let force = try #require(material.evidence.first { $0.pdfRegion != nil && $0.text.contains("acceleration") })
    let power = try #require(material.evidence.first { $0.pdfRegion != nil && $0.text.contains("energy") })
    #expect(force.id != power.id)
    let answer = WikiKnowledgeAnswer(question: "Compare the two formulas", evidence: [force, power],
      coverage: .init(sourceCount: 1, blockCount: 2, unreadablePages: 0, complete: true, semanticComplete: false),
      semanticUsed: false)
    #expect(await model.saveKnowledgeAnswer(answer, in: window))
    let note = try #require(model.snapshot?.documents.first { $0.id == window.selectedDocumentID })
    let concept = WikiKnowledgeConcept(id: "mechanics-formulas", domain: "역학",
      labels: [.init(language: "ko", preferred: "역학 공식", aliases: ["mechanics formulas"])],
      mentions: [.init(evidence: force), .init(evidence: power)])
    let plan = try await workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await workspace.executeKnowledgeConcept(plan)
    let assertion = WikiKnowledgeAssertion(id: "force-assertion", statement: .init(text: force.text,
      citations: [.init(evidenceID: force.id, quote: force.text)]), evidence: [.init(evidence: force), .init(evidence: power, role: .context)])
    #expect(await model.saveKnowledgeAssertion(assertion))
    await model.refresh()
    let conceptNote = try #require(model.snapshot?.documents.first { $0.id == concept.id })
    let assertionNote = try #require(model.snapshot?.documents.first { $0.id == assertion.id })
    var observedBounds: [[WikiPDFBounds]] = []
    for saved in [note, conceptNote, assertionNote] {
      window.selectedDocumentID = saved.id
      await model.loadSelection(window)
      for evidence in [force, power] {
        let link = try #require(saved.declarations.first { $0.target.hasSuffix("#page=1&folio-quote=" + evidence.id) }?.target)
        await model.openMarkdownLink(link, from: saved, in: window)
        let citation = try #require(window.savedCitation)
        guard case .pdf(let preview) = citation.content else { throw WikiError.changedSource }
        #expect(preview.pageIndex == 0 && preview.data == original && !preview.bounds.isEmpty)
        observedBounds.append(preview.bounds)
        window.savedCitation = nil
      }
    }
    #expect(observedBounds[0] != observedBounds[1])
    #expect(observedBounds[0] == observedBounds[2] && observedBounds[1] == observedBounds[3])
    #expect(observedBounds[0] == observedBounds[4] && observedBounds[1] == observedBounds[5])
    #expect(try Data(contentsOf: fixture.root.appending(path: source.relativePath)) == original)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func mixedPDFKeepsNativeTextAndReopensItsImageTableAndFormula() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let (original, crop) = try fixture.mixedPDF()
    let page = try #require(PDFDocument(data: original)?.page(at: 0))
    #expect(page.bounds(for: .cropBox) == crop)
    let images = try WikiPDFImageRegions.regions(in: page)
    #expect(!images.incomplete && images.regions.count == 3)
    #expect(images.regions.allSatisfy { $0.height < crop.height / 4 && crop.contains($0) })
    let baseline = try #require(WikiPDFExtractor.extract(original).first)
    #expect(baseline.text.contains("geology") && baseline.text.contains("CONTROL LABEL"))
    #expect(!baseline.text.contains("COBALT") && !baseline.text.contains("ENERGY"))

    let incoming = fixture.base.appending(path: "Mixed.pdf")
    try original.write(to: incoming)
    let window = WikiWindowState()
    #expect(await model.importSource(incoming, in: window))
    let workspace = try #require(model.workspace)
    let engine = WikiKnowledgeQuery(workspace: workspace)
    let results = try await engine.answer("geology control cobalt energy companion")
    #expect(results.evidence.contains { $0.pdfRegion?.kind != .ocrUnreviewed && $0.text.contains("geology") })
    let controls = results.evidence.filter { $0.text.localizedCaseInsensitiveContains("control") }
    #expect(controls.count == 1 && controls.allSatisfy { $0.pdfRegion?.kind != .ocrUnreviewed })
    let table = try #require(results.evidence.first {
      $0.pdfRegion?.kind == .ocrUnreviewed && $0.text.localizedCaseInsensitiveContains("cobalt")
    })
    let formula = try #require(results.evidence.first {
      $0.pdfRegion?.kind == .ocrUnreviewed && $0.text.localizedCaseInsensitiveContains("energy")
    })
    #expect(!table.text.localizedCaseInsensitiveContains("silver"))
    #expect(formula.text.localizedCaseInsensitiveContains("time"))
    #expect(results.evidence.contains { $0.pdfRegion?.kind == .ocrUnreviewed && $0.text.contains("COMPANION") })
    let imageIndex = try #require(table.pdfRegion?.imageIndex)
    #expect(formula.pdfRegion?.imageIndex != nil && formula.pdfRegion?.imageIndex != imageIndex)

    let answer = WikiKnowledgeAnswer(question: "Find cobalt and the energy formula", evidence: [table, formula],
      coverage: results.coverage, semanticUsed: false)
    let saved = await model.saveKnowledgeAnswer(answer, in: window)
    #expect(saved, Comment(rawValue: model.message ?? "Could not save OCR evidence"))
    let note = try #require(model.snapshot?.documents.first { $0.id == window.selectedDocumentID })
    let concept = WikiKnowledgeConcept(id: "mixed-source-record", labels: [
      .init(language: "ko", preferred: "실험 기록", aliases: ["experimental record"])
    ], mentions: [.init(evidence: table), .init(evidence: formula)])
    let plan = try await workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await workspace.executeKnowledgeConcept(plan)
    let assertion = WikiKnowledgeAssertion(id: "ocr-assertion", statement: .init(text: table.text,
      citations: [.init(evidenceID: table.id, quote: table.text)]), evidence: [.init(evidence: table), .init(evidence: formula, role: .context)])
    #expect(await model.saveKnowledgeAssertion(assertion))
    await model.refresh()
    let conceptNote = try #require(model.snapshot?.documents.first { $0.id == concept.id })
    let assertionNote = try #require(model.snapshot?.documents.first { $0.id == assertion.id })
    var openedRegions: [[WikiPDFBounds]] = []
    for savedNote in [note, conceptNote, assertionNote] {
      window.selectedDocumentID = savedNote.id
      await model.loadSelection(window)
      for (evidence, position) in [(table, CGPoint(x: 102, y: 442)), (formula, CGPoint(x: 150, y: 264))] {
        let live = try await workspace.previewKnowledgePDF(evidence)
        #expect(live.pageIndex == 0 && live.usesOCR && live.data == original)
        let link = try #require(savedNote.declarations.first { $0.target.hasSuffix("#page=1&folio-quote=" + evidence.id) }?.target)
        await model.openMarkdownLink(link, from: savedNote, in: window)
        let citation = try #require(window.savedCitation)
        guard case .pdf(let preview) = citation.content else { throw WikiError.changedSource }
        #expect(preview.pageIndex == 0 && preview.usesOCR && preview.data == original && preview.bounds == live.bounds)
        let expectedX = Double((position.x - crop.minX) / crop.width)
        let expectedY = Double((position.y - crop.minY) / crop.height)
        #expect(preview.bounds.contains {
          $0.isNormalized && abs($0.x - expectedX) < 0.055 && abs($0.y - expectedY) < 0.045
        })
        #expect(window.selectedDocumentID == savedNote.id)
        openedRegions.append(preview.bounds)
        window.savedCitation = nil
      }
    }
    #expect(openedRegions[0] != openedRegions[1])
    #expect(openedRegions[0] == openedRegions[2] && openedRegions[1] == openedRegions[3])
    #expect(openedRegions[0] == openedRegions[4] && openedRegions[1] == openedRegions[5])
    #expect(try Data(contentsOf: fixture.root.appending(path: table.source.relativePath)) == original)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func conceptLinkRepeatIsIdempotentAndExplicitExistingSelectionAddsAnotherQuote() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let original = Data("---\nid: thermal-source\n---\n# Heat\nThermal conductivity describes heat conduction.\n# Units\nThe stated measurement uses W/(m K).\n".utf8)
    try original.write(to: fixture.root.appending(path: "notes/thermal.md"))
    await model.refresh()
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.documentID == "thermal-source" })
    let evidence = try await workspace.knowledgeBlocks(for: source).evidence
    let first = try #require(evidence.first { $0.text.contains("heat conduction") })
    let second = try #require(evidence.first { $0.text.contains("measurement") })
    #expect(await model.saveKnowledgeConcept(name: "열전도율", aliases: ["thermal conductivity"], domain: "physics", evidence: first))
    let existing = try #require(try await workspace.knowledgeConceptInventory().records.first)
    #expect(await model.saveKnowledgeConcept(name: "열전도율", aliases: ["thermal conductivity"], domain: "physics", evidence: first))
    let repeated = try await workspace.knowledgeConceptInventory()
    #expect(repeated.records.count == 1 && repeated.records[0].revision == existing.revision)
    #expect(await model.saveKnowledgeConcept(name: "열전도율", aliases: ["thermal conductivity"], domain: "physics", evidence: second, existing: existing))
    let updated = try await workspace.readKnowledgeConcept(id: existing.concept.id)
    #expect(updated.concept.id == existing.concept.id && updated.relativePath == existing.relativePath)
    #expect(Set(updated.concept.mentions.map { $0.evidence.id }) == Set([first.id, second.id]))
    #expect(updated.revision != existing.revision)
    #expect(try await workspace.knowledgeConceptInventory().records.count == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: "notes").path).count == 2)
    #expect(try Data(contentsOf: fixture.root.appending(path: "notes/thermal.md")) == original)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func conceptRelinkPreservesDefinitionAndClaimBindingAndNewLinksUseTheSharedMerger() async throws {
  let fixture = try await KnowledgeNoteFixture(); defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let bytes = Data("---\nid: thermal\n---\n# Heat\nThermal conductivity describes heat conduction.\n# Unit\nThe measurement uses W/(m K).\n".utf8)
    let note = fixture.root.appendingPathComponent("notes/thermal.md")
    try bytes.write(to: note); await model.refresh()
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.documentID == "thermal" })
    let quotes = try await workspace.knowledgeBlocks(for: source).evidence
    let first = try #require(quotes.first { $0.text.contains("heat conduction") })
    let second = try #require(quotes.first { $0.text.contains("measurement") })
    let concept = WikiKnowledgeConcept(id: "conductivity", domain: "physics", labels: [
      .init(language: "ko", preferred: "열전도율", aliases: ["열전도도"]),
      .init(language: "en", preferred: "thermal conductivity", aliases: ["heat conductivity"])
    ], mentions: [.init(evidence: first, isDefinition: true)])
    let plan = try await workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await workspace.executeKnowledgeConcept(plan)
    let record = try await workspace.readKnowledgeConcept(id: concept.id)
    let claim = WikiKnowledgeAssertion(id: "conduction", statement: .init(text: "재료의 열 전달에 관한 해석",
      citations: [.init(evidenceID: first.id, quote: first.text)], origin: .interpretation),
      conceptIDs: [concept.id], evidence: [.init(evidence: first)])
    let claimPlan = try await workspace.prepareKnowledgeAssertion(claim, operationID: UUID())
    _ = try await workspace.executeKnowledgeAssertion(claimPlan)
    let claimBytes = try await workspace.source(relativePath: claimPlan.relativePath)

    #expect(await model.saveKnowledgeConcept(name: "열전도율", aliases: [], domain: "", evidence: first, existing: record))
    let unchanged = try await workspace.readKnowledgeConcept(id: concept.id)
    #expect(unchanged.revision == record.revision && unchanged.concept == concept)
    #expect(try await workspace.readKnowledgeAssertion(id: claim.id).assertion == claim)

    #expect(await model.saveKnowledgeConcept(name: "열전도율", aliases: ["열 전달 계수"], domain: "", evidence: second, existing: unchanged))
    let linked = try await workspace.readKnowledgeConcept(id: concept.id)
    #expect(linked.concept.domain == "physics" && linked.concept.labels.count == 2)
    #expect(linked.concept.labels[0].aliases == ["열전도도", "열 전달 계수"])
    #expect(linked.concept.labels[1] == concept.labels[1])
    #expect(linked.concept.mentions.first == concept.mentions.first)
    #expect(Set(linked.concept.mentions.map(\.evidence.id)) == [first.id, second.id])
    // A new alias and a non-defining mention leave the meaning and the claim intact.
    #expect(try await workspace.readKnowledgeAssertion(id: claim.id).assertion == claim)
    #expect(try await workspace.source(relativePath: claimPlan.relativePath) == claimBytes)
    #expect(!(await model.saveKnowledgeConcept(name: "열전도율", aliases: [], domain: "", evidence: second, existing: record)))
    #expect(try await workspace.readKnowledgeConcept(id: concept.id).revision == linked.revision)
    // Promoting the same quotation to a definition changes the actual meaning digest.
    let changed = WikiKnowledgeConcept(id: concept.id, domain: concept.domain, labels: linked.concept.labels,
      mentions: [.init(evidence: second, isDefinition: true)])
    let update = try await workspace.prepareKnowledgeConcept(changed, relativePath: linked.relativePath,
      expectedRevision: linked.revision, operationID: UUID())
    _ = try await workspace.executeKnowledgeConcept(update)
    await #expect(throws: WikiError.changedSource) { try await workspace.readKnowledgeAssertion(id: claim.id) }
    #expect(try await workspace.reviewKnowledgeAssertion(id: claim.id).requiresConceptReview)
    #expect(try await workspace.source(relativePath: claimPlan.relativePath) == claimBytes)
    #expect(try Data(contentsOf: note) == bytes)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func incompleteConceptInventoryCannotAuthorizeANewDuplicate() async throws {
  let fixture = try await KnowledgeNoteFixture(); defer { fixture.cleanup() }
  let model = fixture.model
  do {
    try Data("---\nid: source\n---\n# Material\nAn original material statement.\n".utf8)
      .write(to: fixture.root.appendingPathComponent("notes/source.md"))
    await model.refresh()
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first)
    let quote = try #require(try await workspace.knowledgeBlocks(for: source).evidence.first)
    let concept = WikiKnowledgeConcept(id: "unreadable", labels: [.init(language: "ko", preferred: "재료")], mentions: [.init(evidence: quote)])
    let plan = try await workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await workspace.executeKnowledgeConcept(plan)
    let metadata = try #require(try WikiOntologyRecord.read(bytes: plan.replacementBytes))
    var fields = metadata.fields; fields["schemaVersion"] = .number("99")
    let unsupported = try WikiOntologyRecord.replacingRecord(in: plan.replacementBytes, with: WikiOntologyRecord(fields: fields))
    try unsupported.write(to: fixture.root.appendingPathComponent(plan.relativePath))
    #expect(try await workspace.knowledgeConceptInventory().diagnostics.isEmpty == false)
    let files = try FileManager.default.contentsOfDirectory(atPath: fixture.root.appendingPathComponent("notes").path)
    #expect(!(await model.saveKnowledgeConcept(name: "재료", aliases: [], domain: "", evidence: quote)))
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appendingPathComponent("notes").path) == files)
    #expect(try await workspace.source(relativePath: plan.relativePath) == unsupported)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func assertionSaveReusesIdenticalClaimAndUpdatesItsFacetsInPlace() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let original = Data("---\nid: measurement\n---\n# Result\nThe coefficient is 42 W/(m K) at 20 °C.\n# Unit\nW/(m K)\n# Edition\nEdition 2\n".utf8)
    try original.write(to: fixture.root.appending(path: "notes/measurement.md"))
    await model.refresh()
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.documentID == "measurement" })
    let evidence = try await workspace.knowledgeBlocks(for: source).evidence
    let result = try #require(evidence.first { $0.text.contains("42") })
    let header = try #require(evidence.first { $0.text.hasPrefix("# Unit\n") })
    let cover = try #require(evidence.first { $0.text.contains("Edition 2") })
    func field(_ text: String, _ quote: WikiKnowledgeEvidence) -> WikiKnowledgeAssertionText {
      .init(text: text, citations: [.init(evidenceID: quote.id, quote: quote.text)])
    }
    func assertion(_ id: String, conditions: [WikiKnowledgeAssertionText] = []) -> WikiKnowledgeAssertion {
      .init(id: id, statement: field("The coefficient is 42 W/(m K) at 20 °C.", result), conditions: conditions,
        value: field("42", result), unit: field("W/(m K)", header), edition: field("Edition 2", cover),
        evidence: [.init(evidence: result), .init(evidence: header, role: .context), .init(evidence: cover, role: .context)])
    }
    #expect(await model.saveKnowledgeAssertion(assertion("coefficient")))
    let first = try await workspace.readKnowledgeAssertion(id: "coefficient")
    #expect(await model.saveKnowledgeAssertion(assertion("new-ui-identity")))
    #expect(try await workspace.knowledgeAssertionInventory().records.count == 1)
    #expect(try await workspace.readKnowledgeAssertion(id: "coefficient").revision == first.revision)
    #expect(await model.saveKnowledgeAssertion(assertion("coefficient", conditions: [field("20 °C", result)]), existing: first))
    let updated = try await workspace.readKnowledgeAssertion(id: "coefficient")
    #expect(updated.relativePath == first.relativePath && updated.revision != first.revision)
    let unitField = try #require(updated.assertion.unit)
    let unitEvidence = try #require(try updated.assertion.sourceEvidence(for: unitField).first)
    let selection = try await FolioKnowledgeSourceSelection.load(unitEvidence, in: workspace)
    guard case .markdown(let document, let sectionID, _) = selection.content else { throw WikiError.changedSource }
    #expect(document.revision == source.revision && sectionID == header.markdownReference?.sectionID)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: "notes").path).count == 2)
    #expect(try Data(contentsOf: fixture.root.appending(path: source.relativePath)) == original)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func assertionDuplicateLookupChecksContentBeforePaginationAndFailsClosedOnUnreadableRecords() async throws {
  let fixture = try await KnowledgeNoteFixture()
  defer { fixture.cleanup() }
  let model = fixture.model
  do {
    let statement = "This original statement retains every qualifying phrase so that a caller can review the exact same content without relying on a truncated search prefix."
    let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    let cases = (0..<102).map { "C" + String(alphabet[$0 / 26]) + String(alphabet[$0 % 26]) }
    let original = Data(("---\nid: duplicate-source\n---\n# Measurements\n" + statement + "\n"
      + cases.joined(separator: "\n") + "\n").utf8)
    try original.write(to: fixture.root.appending(path: "notes/duplicate-source.md"))
    await model.refresh()
    let workspace = try #require(model.workspace)
    let source = try #require(try await workspace.knowledgeInventory().sources.first { $0.documentID == "duplicate-source" })
    let evidence = try #require(try await workspace.knowledgeBlocks(for: source).evidence.first { $0.text.contains(cases[101]) })
    func assertion(_ id: String, index: Int) -> WikiKnowledgeAssertion {
      func field(_ text: String) -> WikiKnowledgeAssertionText {
        .init(text: text, citations: [.init(evidenceID: evidence.id, quote: evidence.text)])
      }
      return .init(id: id, statement: field(statement), conditions: [field(cases[index])], evidence: [.init(evidence: evidence)])
    }
    // One prepared rendering supplies 101 valid, distinct source records. The fixture
    // does not execute 101 approvals merely to exercise the duplicate lookup boundary.
    let template = assertion("claim-template", index: 0)
    let plan = try await workspace.prepareKnowledgeAssertion(template, operationID: UUID())
    let envelope = try #require(try WikiOntologyRecord.read(bytes: plan.replacementBytes))
    for index in 0..<101 {
      let id = String(format: "claim-%03d", index)
      let value = assertion(id, index: index)
      var fields = envelope.fields
      let typed = try #require(try WikiJSONValue.parse(JSONEncoder().encode(value)).objectValue)
      for (key, entry) in typed { fields[key] = entry }
      let renamedTemplate = plan.after
        .replacingOccurrences(of: "\nid: \"claim-template\"\n", with: "\nid: \"" + id + "\"\n")
      let bytes = try WikiOntologyRecord.replacingRecord(in: Data(renamedTemplate.utf8), with: WikiOntologyRecord(fields: fields))
      let text = String(decoding: bytes, as: UTF8.self)
        .replacingOccurrences(of: "- " + cases[0] + "\n", with: "- " + cases[index] + "\n")
      try Data(text.utf8).write(to: fixture.root.appending(path: "notes/" + id + ".md"))
    }
    await model.refresh()
    let limited = try await workspace.knowledgeAssertionInventory(query: String(statement.prefix(120)), limit: 100)
    #expect(!limited.complete && limited.records.count == 100)
    #expect(!limited.records.contains { $0.assertion.id == "claim-100" })
    let repeated = assertion("new-ui-identity", index: 100)
    #expect(try repeated.contentDigest() == assertion("claim-100", index: 100).contentDigest())
    #expect(await model.saveKnowledgeAssertion(repeated))
    #expect(!FileManager.default.fileExists(atPath: fixture.root.appending(path: "notes/new-ui-identity.md").path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: "notes").path).count == 102)
    let distinct = assertion("distinct-claim", index: 101)
    #expect(await model.saveKnowledgeAssertion(distinct))
    #expect(try await workspace.readKnowledgeAssertion(id: distinct.id).assertion == distinct)
    let unreadable = fixture.root.appending(path: "notes/claim-000.md")
    let bytes = try Data(contentsOf: unreadable)
    try Data(String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "## 주장", with: "## Changed claim body").utf8).write(to: unreadable)
    let unavailable = WikiKnowledgeAssertion(id: "unreadable-check", statement: distinct.statement,
      polarity: .affirmed, conditions: distinct.conditions, evidence: distinct.evidence)
    #expect(!(await model.saveKnowledgeAssertion(unavailable)))
    #expect(model.message?.contains("중복 여부") == true)
    #expect(!FileManager.default.fileExists(atPath: fixture.root.appending(path: "notes/unreadable-check.md").path))
    #expect(try Data(contentsOf: fixture.root.appending(path: source.relativePath)) == original)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func personalMobileSaveKeepsIdentityAndCreatesTypedRelationWithoutExtraApproval() async throws {
  let f = try await KnowledgeNoteFixture(); defer { f.cleanup() }
  let model = f.model
  do {
    #expect(await model.savePersonalKnowledgeConcept(id: "recall", name: "회상 연습", aliases: ["active recall"],
      domain: "학습", definition: "내가 이해한 것을 다시 설명한다.", nodeKind: .concept))
    #expect(await model.savePersonalKnowledgeConcept(id: "learning", name: "학습 전략", aliases: [],
      domain: "학습", definition: "", nodeKind: .concept))
    let workspace = try #require(model.workspace)
    let inventory = try await workspace.knowledgeGraphInventory()
    let revisions = Dictionary(uniqueKeysWithValues: inventory.concepts.map { ($0.concept.id, $0.revision) })
    #expect(await model.saveKnowledgeBinaryRelation(id: "my-relation",
      subject: .init(kind: .concept, recordID: "recall"), predicateID: "urn:folio:predicate:broader",
      object: .init(kind: .concept, recordID: "learning"), expectedConceptRevisions: revisions,
      schemaRevision: inventory.schemaRevision))
    let saved = try await workspace.readKnowledgeAssertion(id: "my-relation")
    #expect(saved.assertion.schemaVersion == 2 && saved.assertion.statement.origin == .unquoted)
    #expect(try model.draftStore.knowledgeSubmission(for: "assertion:my-relation") == nil)
    #expect(try model.draftStore.knowledgeSubmission(for: "profile:my-relation") == nil)
    let first = try await workspace.readKnowledgeConcept(id: "recall")
    #expect(await model.savePersonalKnowledgeConcept(id: "recall", name: "인출 연습", aliases: [],
      domain: "내 공부", definition: "", nodeKind: .concept, expectedRevision: first.revision),
      Comment(rawValue: model.message ?? "Personal concept edit failed"))
    let edited = try await workspace.readKnowledgeConcept(id: "recall")
    #expect(edited.concept.labels.first?.preferred == "인출 연습")
    #expect(edited.concept.definition == nil && edited.concept.domain == "내 공부")
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func personalEditsPreserveRetiredConceptThoughtAndRelationState() async throws {
  let f = try await KnowledgeNoteFixture(); defer { f.cleanup() }
  let model = f.model
  do {
    let workspace = try #require(model.workspace)
    for id in ["a", "b", "mine"] {
      #expect(await model.savePersonalKnowledgeConcept(id: id, name: id, aliases: [], domain: "", definition: "", nodeKind: .concept))
    }
    #expect(await model.savePersonalKnowledgeAssertion(id: "thought", statement: "내 생각", conceptIDs: []))
    let inventory = try await workspace.knowledgeGraphInventory()
    let revisions = Dictionary(uniqueKeysWithValues: inventory.concepts.map { ($0.concept.id, $0.revision) })
    #expect(await model.saveKnowledgeBinaryRelation(id: "link", subject: .init(kind: .concept, recordID: "a"),
      predicateID: "urn:folio:predicate:broader", object: .init(kind: .concept, recordID: "b"),
      expectedConceptRevisions: revisions, schemaRevision: inventory.schemaRevision))
    for reference in [RecordReference(kind: .concept, recordID: "mine"),
      .init(kind: .assertion, recordID: "thought"), .init(kind: .assertion, recordID: "link")] {
      let node = try await workspace.knowledgeGraphNode(reference)
      #expect(await model.retireKnowledgeRecord(reference, expectedRevision: node.revision), Comment(rawValue: model.message ?? "Retirement failed"))
    }
    let concept = try await workspace.readKnowledgeConcept(id: "mine")
    #expect(await model.savePersonalKnowledgeConcept(id: "mine", name: "수정한 이름", aliases: [], domain: "", definition: "",
      nodeKind: .concept, expectedRevision: concept.revision))
    let thought = try await workspace.readKnowledgeAssertion(id: "thought")
    #expect(await model.savePersonalKnowledgeAssertion(id: "thought", statement: "수정한 생각", conceptIDs: [], expectedRevision: thought.revision))
    let link = try await workspace.readKnowledgeAssertion(id: "link")
    let profile = try await workspace.readKnowledgeProfile()
    #expect(await model.saveKnowledgeBinaryRelation(id: "link", subject: .init(kind: .concept, recordID: "a"),
      predicateID: "urn:folio:predicate:broader", object: .init(kind: .concept, recordID: "b"), expectedConceptRevisions: revisions,
      schemaRevision: profile.revision, conditions: ["이전 기록의 조건 수정"], expectedRevision: link.revision))
    #expect(try await workspace.readKnowledgeConcept(id: "mine").concept.state == .retired)
    #expect(try await workspace.readKnowledgeAssertion(id: "thought").assertion.state == .retired)
    #expect(try await workspace.readKnowledgeAssertion(id: "link").assertion.state == .retired)
    let graph = try await workspace.knowledgeGraphRelations(node: .init(kind: .concept, recordID: "a"))
    #expect(graph.result.relations.isEmpty)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test(arguments: [KnowledgeProvenance.Origin.modelProposal, .automation])
func hostOriginPersonalRecordsKeepAuthorshipThroughAppEditsAndRetirement(origin: KnowledgeProvenance.Origin) async throws {
  let f = try await KnowledgeNoteFixture(); defer { f.cleanup() }
  let model = f.model
  do {
    let workspace = try #require(model.workspace)
    let provenance = KnowledgeProvenance(origin: origin,
      providerID: origin == .automation ? "folio.cli" : "folio.test.connector.v1",
      inputDigest: SourceDigest.sha256("actual fixture input"))
    #expect(try JSONDecoder().decode(KnowledgeProvenance.self, from: JSONEncoder().encode(provenance)) == provenance)
    if origin == .automation {
      #expect(throws: WikiError.self) { try KnowledgeProvenance(origin: .automation).validated() }
      #expect(throws: WikiError.self) { try KnowledgeProvenance(origin: .automation, providerID: "folio.cli", inputDigest: "invalid").validated() }
    }
    for id in ["a", "b"] {
      #expect(await model.savePersonalKnowledgeConcept(id: id, name: id, aliases: [], domain: "", definition: "", nodeKind: .concept))
    }
    let profilePlan = try await workspace.prepareKnowledgeProfile(.personal, expectedRevision: nil, operationID: UUID())
    _ = try await workspace.executeKnowledgeProfile(profilePlan)
    let concept = WikiKnowledgeConcept(id: "agent-concept", domain: "기존 분야",
      labels: [.init(language: "ko", preferred: "모델의 이름", aliases: ["지울 별칭"])], mentions: [], nodeKind: .concept,
      definition: .init(text: "초기 정의", citations: [], origin: .unquoted), provenance: provenance)
    let conceptPlan = try await workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await workspace.executeKnowledgeConcept(conceptPlan)
    let thought = WikiKnowledgeAssertion(id: "agent-thought",
      statement: .init(text: "초기 생각", citations: [], origin: .unquoted), evidence: [], form: .text, provenance: provenance)
    let thoughtPlan = try await workspace.prepareKnowledgeAssertion(thought, operationID: UUID())
    _ = try await workspace.executeKnowledgeAssertion(thoughtPlan)
    let relation = WikiKnowledgeAssertion(id: "agent-link",
      statement: .init(text: "상위 개념", citations: [], origin: .unquoted), polarity: .affirmed,
      conceptIDs: ["a", "b"], evidence: [], form: .binary(subject: .init(kind: .concept, recordID: "a"),
        predicateID: "urn:folio:predicate:broader", object: .node(.init(kind: .concept, recordID: "b"))), provenance: provenance)
    let review = try await workspace.knowledgeGraphReview(for: relation)
    let relationPlan = try await workspace.prepareKnowledgeAssertion(relation, graphReview: review, operationID: UUID())
    _ = try await workspace.executeKnowledgeAssertion(relationPlan)

    #expect(folioKnowledgeCanEditPersonalConcept(concept))
    #expect(folioKnowledgeCanEditPersonalAssertion(thought))
    #expect(folioKnowledgeCanEditPersonalAssertion(relation))
    let originLabel = origin == .automation ? "Mac CLI에서 작성" : "모델 제안에서 시작"
    #expect(folioKnowledgeOrigin(provenance, hasEvidence: false) == originLabel + " · 외부 인용 없음")
    let qualifiedThought = WikiKnowledgeAssertion(id: "qualified",
      statement: thought.statement, conditions: [.init(text: "별도 조건", citations: [], origin: .unquoted)],
      evidence: [], form: .text, provenance: provenance)
    #expect(!folioKnowledgeCanEditPersonalAssertion(qualifiedThought))
    let quotedConcept = WikiKnowledgeConcept(id: "quoted-concept", labels: concept.labels, mentions: [], nodeKind: .concept,
      definition: .init(text: "원문 표현", citations: [], origin: .quoted), provenance: provenance)
    #expect(!folioKnowledgeCanEditPersonalConcept(quotedConcept))

    // Existing model records retain their exact historical renderer, while new
    // records use a label that does not claim an unobserved manual review.
    let original = try await workspace.readKnowledgeConcept(id: concept.id)
    let originalBytes = try Data(contentsOf: f.root.appendingPathComponent(original.relativePath))
    let originalText = String(decoding: originalBytes, as: UTF8.self)
    #expect(originalText.contains("\n\n" + originLabel + "\n"))
    let legacyURL = f.root.appendingPathComponent(original.relativePath)
    var editBaseline = original
    if origin == .modelProposal {
      let legacyText = originalText.replacingOccurrences(of: "\n\n모델 제안에서 시작\n", with: "\n\n모델 제안 · 사용자 채택\n")
      try Data(legacyText.utf8).write(to: legacyURL)
      editBaseline = try await workspace.readKnowledgeConcept(id: concept.id)
      #expect(editBaseline.concept.provenance == provenance)
      try Data(legacyText.replacingOccurrences(of: "모델 제안 · 사용자 채택", with: "모델 제안 · 자동 확인 완료").utf8).write(to: legacyURL)
      await #expect(throws: WikiError.self) { try await workspace.readKnowledgeConcept(id: concept.id) }
      try Data(legacyText.utf8).write(to: legacyURL)
    }

    #expect(await model.savePersonalKnowledgeConcept(id: concept.id, name: "수정한 이름", aliases: [], domain: "새 분야",
      definition: "", nodeKind: .concept, expectedRevision: editBaseline.revision), Comment(rawValue: model.message ?? "Host-origin concept edit failed"))
    let editedConcept = try await workspace.readKnowledgeConcept(id: concept.id)
    #expect(editedConcept.concept.provenance == provenance && editedConcept.concept.state == .accepted)
    #expect(editedConcept.concept.domain == "새 분야" && editedConcept.concept.definition == nil)
    #expect(!editedConcept.concept.labels.flatMap(\.aliases).contains("지울 별칭"))
    #expect(!String(decoding: try Data(contentsOf: legacyURL), as: UTF8.self).contains("모델 제안 · 사용자 채택"))
    let originalThought = try await workspace.readKnowledgeAssertion(id: thought.id)
    #expect(await model.savePersonalKnowledgeAssertion(id: thought.id, statement: "수정한 생각", conceptIDs: [],
      expectedRevision: originalThought.revision), Comment(rawValue: model.message ?? "Model thought edit failed"))
    let originalRelation = try await workspace.readKnowledgeAssertion(id: relation.id)
    let schema = try await workspace.readKnowledgeProfile()
    let inventory = try await workspace.knowledgeGraphInventory()
    let revisions = Dictionary(uniqueKeysWithValues: inventory.concepts.filter { ["a", "b"].contains($0.concept.id) }
      .map { ($0.concept.id, $0.revision) })
    #expect(await model.saveKnowledgeBinaryRelation(id: relation.id, subject: .init(kind: .concept, recordID: "a"),
      predicateID: "urn:folio:predicate:broader", object: .init(kind: .concept, recordID: "b"),
      expectedConceptRevisions: revisions, schemaRevision: schema.revision, conditions: ["사용자가 추가한 조건"],
      expectedRevision: originalRelation.revision), Comment(rawValue: model.message ?? "Model relation edit failed"))
    for id in [thought.id, relation.id] {
      let current = try await workspace.readKnowledgeAssertion(id: id)
      #expect(current.assertion.provenance == provenance && current.assertion.state == .accepted)
    }

    for reference in [RecordReference(kind: .concept, recordID: concept.id),
      .init(kind: .assertion, recordID: thought.id), .init(kind: .assertion, recordID: relation.id)] {
      let node = try await workspace.knowledgeGraphNode(reference)
      #expect(await model.retireKnowledgeRecord(reference, expectedRevision: node.revision), Comment(rawValue: model.message ?? "Model retirement failed"))
    }
    let retiredConcept = try await workspace.readKnowledgeConcept(id: concept.id)
    let retiredThought = try await workspace.readKnowledgeAssertion(id: thought.id)
    let retiredRelation = try await workspace.readKnowledgeAssertion(id: relation.id)
    #expect(await model.savePersonalKnowledgeConcept(id: concept.id, name: "철회한 이름 정리", aliases: [], domain: "",
      definition: "철회한 정의 정리", nodeKind: .concept, expectedRevision: retiredConcept.revision))
    #expect(await model.savePersonalKnowledgeAssertion(id: thought.id, statement: "철회한 생각 정리", conceptIDs: [],
      expectedRevision: retiredThought.revision))
    #expect(await model.saveKnowledgeBinaryRelation(id: relation.id, subject: .init(kind: .concept, recordID: "a"),
      predicateID: "urn:folio:predicate:broader", object: .init(kind: .concept, recordID: "b"),
      expectedConceptRevisions: revisions, schemaRevision: schema.revision, expectedRevision: retiredRelation.revision))
    let finalConcept = try await workspace.readKnowledgeConcept(id: concept.id)
    #expect(finalConcept.concept.provenance == provenance && finalConcept.concept.state == .retired)
    #expect(finalConcept.concept.domain.isEmpty)
    for id in [thought.id, relation.id] {
      let current = try await workspace.readKnowledgeAssertion(id: id)
      #expect(current.assertion.provenance == provenance && current.assertion.state == .retired)
    }
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func recoveredRetirementIsObservedWithoutCreatingAnotherWrite() async throws {
  let f = try await KnowledgeNoteFixture(); defer { f.cleanup() }
  let model = f.model
  do {
    let workspace = try #require(model.workspace)
    #expect(await model.savePersonalKnowledgeConcept(id: "mine", name: "내 개념", aliases: [], domain: "", definition: "", nodeKind: .concept))
    let record = try await workspace.readKnowledgeConcept(id: "mine")
    let reference = RecordReference(kind: .concept, recordID: "mine")
    let plan = try await workspace.prepareKnowledgeRetirement(reference, expectedRevision: record.revision, operationID: UUID())
    let pending = FolioSubmittedDocument(id: "mine", plan: plan, sourceRoot: workspace.root,
      requestIdentity: "retire:" + reference.id + ":" + record.revision)
    try model.draftStore.storeKnowledgeSubmission(pending, for: "concept:mine")
    _ = try await workspace.executeKnowledgeConcept(plan)
    let receiptDirectory = await workspace.receiptDirectory
    try FileManager.default.removeItem(at: receiptDirectory.appendingPathComponent(plan.operationID.uuidString + ".json"))
    #expect(await model.retireKnowledgeRecord(reference, expectedRevision: record.revision))
    #expect(try model.draftStore.knowledgeSubmission(for: "concept:mine") == nil)
    #expect(try await workspace.readKnowledgeConcept(id: "mine").concept.state == .retired)
    #expect(try FileManager.default.contentsOfDirectory(atPath: workspace.root.appendingPathComponent("notes").path).count == 1)
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func recoveredPersonalCommitIsObservedBeforeNewWritesAndCannotDiscardNewerTyping() async throws {
  let f = try await KnowledgeNoteFixture(); defer { f.cleanup() }
  let model = f.model
  do {
    let workspace = try #require(model.workspace)
    let concept = WikiKnowledgeConcept(id: "recovered", labels: [.init(language: "und", preferred: "이전 이름", aliases: [])],
      mentions: [], nodeKind: .concept, provenance: .init(origin: .userAuthored))
    let plan = try await workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    let identity = "personal-concept:" + SourceDigest.sha256(try encoder.encode(concept)) + ":"
    let pending = FolioSubmittedDocument(id: concept.id, plan: plan, sourceRoot: workspace.root, requestIdentity: identity)
    try model.draftStore.storeKnowledgeSubmission(pending, for: "concept:recovered")
    _ = try await workspace.executeKnowledgeConcept(plan)
    // Restart the recovery owner; its operation identity comes from disk.
    let repository = FolioDraftRepository(url: f.base.appending(path: "drafts.json"))
    try model.draftStore.bind(repository)
    #expect(await model.savePersonalKnowledgeConcept(id: "recovered", name: "이전 이름", aliases: [],
      domain: "", definition: "", nodeKind: .concept))
    #expect(try await workspace.readKnowledgeConcept(id: concept.id).revision == plan.resultRevision)
    try model.draftStore.storeKnowledgeSubmission(pending, for: "concept:recovered")
    #expect(!(await model.savePersonalKnowledgeConcept(id: "recovered", name: "아직 저장하지 않은 새 이름", aliases: [],
      domain: "", definition: "", nodeKind: .concept)))
    #expect(model.message?.contains("초안은 보존") == true)
    #expect(try await workspace.knowledgeGraphInventory().concepts.count == 1)
    #expect(try await workspace.readKnowledgeConcept(id: concept.id).revision == plan.resultRevision)
  } catch { await model.close(); throw error }
  await model.close()
}
@Test func interruptedUpdateWithoutIntentCanBeObservedAsAbsentAndExplicitlySavedAgain() async throws {
  let f = try await KnowledgeNoteFixture(); defer { f.cleanup() }
  let model = f.model
  do {
    #expect(await model.savePersonalKnowledgeConcept(id: "editable", name: "처음", aliases: [],
      domain: "", definition: "", nodeKind: .concept))
    let workspace = try #require(model.workspace)
    let original = try await workspace.readKnowledgeConcept(id: "editable")
    let edited = WikiKnowledgeConcept(id: "editable", labels: [.init(language: "und", preferred: "다음", aliases: [])],
      mentions: [], nodeKind: .concept, provenance: .init(origin: .userAuthored))
    let prepared = try await workspace.prepareKnowledgeConcept(edited, relativePath: original.relativePath,
      expectedRevision: original.revision, operationID: UUID())
    let pending = FolioSubmittedDocument(id: "editable", plan: prepared, sourceRoot: workspace.root, requestIdentity: "interrupted")
    try model.draftStore.storeKnowledgeSubmission(pending, for: "concept:editable")
    // Persisted submission, but execution never reached the writer intent.
    if case .notObserved = await pending.observe(in: workspace) { }
    else { Issue.record("An unchanged previous revision with no intent must remain retryable.") }
    #expect(!(await model.savePersonalKnowledgeConcept(id: "editable", name: "다음", aliases: [],
      domain: "", definition: "", nodeKind: .concept, expectedRevision: original.revision)))
    #expect(try model.draftStore.knowledgeSubmission(for: "concept:editable") == nil)
    #expect(await model.savePersonalKnowledgeConcept(id: "editable", name: "다음", aliases: [],
      domain: "", definition: "", nodeKind: .concept, expectedRevision: original.revision))
    #expect(try await workspace.readKnowledgeConcept(id: "editable").concept.labels.first?.preferred == "다음")
  } catch { await model.close(); throw error }
  await model.close()
}

@Test func historicalProfileCommitCannotPermanentlyBlockAReviewedNewSchema() async throws {
  let f = try await KnowledgeNoteFixture(); defer { f.cleanup() }
  let model = f.model
  do {
    for id in ["a", "b"] {
      #expect(await model.savePersonalKnowledgeConcept(id: id, name: id, aliases: [],
        domain: "", definition: "", nodeKind: .concept))
    }
    let workspace = try #require(model.workspace)
    let oldSchema = try await workspace.readKnowledgeProfile()
    let assertion = WikiKnowledgeAssertion(id: "after-profile",
      statement: .init(text: "상위 개념", citations: [], origin: .unquoted), polarity: .affirmed,
      conceptIDs: ["a", "b"], evidence: [],
      form: .binary(subject: .init(kind: .concept, recordID: "a"), predicateID: "urn:folio:predicate:broader",
        object: .node(.init(kind: .concept, recordID: "b"))), provenance: .init(origin: .userAuthored))
    let plan = try await workspace.prepareKnowledgeProfile(.personal, expectedRevision: oldSchema.revision, operationID: UUID())
    let pending = FolioSubmittedDocument(id: assertion.id, plan: plan, sourceRoot: workspace.root,
      requestIdentity: "binary:" + (try assertion.contentDigest()) + ":")
    try model.draftStore.storeKnowledgeSubmission(pending, for: "profile:" + assertion.id)
    _ = try await workspace.executeKnowledgeProfile(plan)
    let extra = PredicateDefinition(id: "urn:mine:uses", label: "활용한다", definition: "내 대상에서 활용한다.",
      subjectKinds: [.concept], objectKinds: [.individual])
    let update = try await workspace.prepareKnowledgeProfile(.init(predicates: OntologyProfile.personal.predicates + [extra]),
      expectedRevision: plan.resultRevision, operationID: UUID())
    _ = try await workspace.executeKnowledgeProfile(update)
    let inventory = try await workspace.knowledgeGraphInventory()
    let revisions = Dictionary(uniqueKeysWithValues: inventory.concepts.map { ($0.concept.id, $0.revision) })
    #expect(!(await model.saveKnowledgeBinaryRelation(id: assertion.id,
      subject: .init(kind: .concept, recordID: "a"), predicateID: "urn:folio:predicate:broader",
      object: .init(kind: .concept, recordID: "b"), expectedConceptRevisions: revisions, schemaRevision: oldSchema.revision)))
    #expect(try model.draftStore.knowledgeSubmission(for: "profile:" + assertion.id) == nil)
    #expect(await model.saveKnowledgeBinaryRelation(id: assertion.id,
      subject: .init(kind: .concept, recordID: "a"), predicateID: "urn:folio:predicate:broader",
      object: .init(kind: .concept, recordID: "b"), expectedConceptRevisions: revisions, schemaRevision: inventory.schemaRevision),
      Comment(rawValue: model.message ?? "Reviewed profile did not recover"))
    #expect(try await workspace.knowledgeGraphInventory().assertions.count == 1)
  } catch { await model.close(); throw error }
  await model.close()
}
}

@MainActor private final class CommandLifetimeProbe: FolioAppCommandLifetime {
  private let check: @MainActor () async -> Void
  private(set) var revoked = false
  private(set) var drained = false
  init(_ check: @escaping @MainActor () async -> Void) { self.check = check }
  func revoke() { revoked = true }
  func drain() async { await check(); drained = true }
}

@MainActor struct KnowledgeNoteFixture {
  let base: URL
  let root: URL
  let model: WikiAppModel
  let defaults: UserDefaults
  let defaultsName: String
  init() async throws {
    base = FileManager.default.temporaryDirectory.appending(path: "FolioKnowledgeNote-" + UUID().uuidString)
    root = base.appending(path: "Source")
    defaultsName = "FolioKnowledgeNote-" + UUID().uuidString
    defaults = try #require(UserDefaults(suiteName: defaultsName))
    try WikiWorkspace.create(at: root, name: "Knowledge note")
    model = try await Self.open(base: base, root: root, defaults: defaults)
  }
  func reopen() async throws -> WikiAppModel {
    try await Self.open(base: base, root: root, defaults: defaults)
  }
  private static func open(base: URL, root: URL, defaults: UserDefaults) async throws -> WikiAppModel {
    let storage = FolioStorageAccess()
    let state = base.appending(path: "State")
    let session = FolioWorkspaceSession(defaults: defaults, storageAccess: storage, stateRoot: { state }, applyIndex: { _ in })
    let model = WikiAppModel(session: session, storageAccess: storage, history: FolioLibraryHistory(defaults: defaults),
      nearbyEnabled: false, migrateLegacyStorage: false)
    let repository = FolioDraftRepository(url: base.appending(path: "drafts.json"))
    let location = WikiWorkspaceLocation.externalMac(bookmark: try WikiWorkspaceAccess.bookmark(for: root))
    _ = try await session.open(location, preserveNavigation: false, willReplace: {}, didLoad: { _ in
      try model.draftStore.bind(repository)
    })
    return model
  }
  func cleanup() {
    defaults.removePersistentDomain(forName: defaultsName)
    try? FileManager.default.removeItem(at: base)
  }
  func pdf(_ text: String, firstPage: String? = nil, nextLine: String? = nil) throws -> Data {
    let storage = NSMutableData()
    let consumer = try #require(CGDataConsumer(data: storage))
    var media = CGRect(x: 0, y: 0, width: 612, height: 792)
    let context = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
    let pages = firstPage.map { [$0, text] } ?? [text]
    for (index, page) in pages.enumerated() {
      context.beginPDFPage(nil)
      let lines = index == pages.count - 1 ? [page, nextLine].compactMap { $0 } : [page]
      for (lineIndex, text) in lines.enumerated() {
        context.textMatrix = .identity; context.textPosition = CGPoint(x: 72, y: 700 - lineIndex * 38)
        let line = NSAttributedString(string: text, attributes: [
          NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        ])
        CTLineDraw(CTLineCreateWithAttributedString(line as CFAttributedString), context)
      }
      context.endPDFPage()
    }
    context.closePDF()
    return storage as Data
  }

  func mixedPDF() throws -> (Data, CGRect) {
    func draw(_ text: String, into context: CGContext, x: CGFloat, y: CGFloat, scale: CGFloat = 1) {
      let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 24 * scale, nil)
      let line = NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
      ])
      context.textMatrix = .identity
      context.textPosition = CGPoint(x: x * scale, y: y * scale)
      CTLineDraw(CTLineCreateWithAttributedString(line as CFAttributedString), context)
    }
    func drawImage(in context: CGContext, at area: CGRect, text: [(String, CGFloat, CGFloat)]) throws {
      let raster = try #require(CGContext(data: nil, width: Int(area.width * 2), height: Int(area.height * 2),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
      raster.setFillColor(gray: 1, alpha: 1)
      raster.fill(CGRect(x: 0, y: 0, width: area.width * 2, height: area.height * 2))
      for (label, x, y) in text { draw(label, into: raster, x: x - area.minX, y: y - area.minY, scale: 2) }
      context.draw(try #require(raster.makeImage()), in: area)
    }

    let storage = NSMutableData()
    let consumer = try #require(CGDataConsumer(data: storage))
    var media = CGRect(x: 0, y: 0, width: 612, height: 792)
    var crop = CGRect(x: 38, y: 41, width: 530, height: 700)
    let cropBytes = withUnsafeBytes(of: &crop) { Data($0) }
    let context = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
    context.beginPDFPage([kCGPDFContextCropBox as String: cropBytes] as CFDictionary)
    try drawImage(in: context, at: CGRect(x: 90, y: 603, width: 460, height: 52),
      text: [("CONTROL LABEL COMPANION", 100, 622)])
    var cells: [(String, CGFloat, CGFloat)] = []
    for (row, y) in zip([["ELEMENT", "MASS", "RATIO"], ["COBALT", "59", "HIGH"], ["SILVER", "108", "LOW"]],
      [480, 442, 404] as [CGFloat]) {
      for (x, label) in zip([102, 251, 405] as [CGFloat], row) { cells.append((label, x, y)) }
    }
    try drawImage(in: context, at: CGRect(x: 90, y: 391, width: 445, height: 119), text: cells)
    try drawImage(in: context, at: CGRect(x: 140, y: 250, width: 350, height: 60), text: [("P = ENERGY / TIME", 150, 264)])
    draw("The geology chapter.", into: context, x: 100, y: 690)
    context.setTextDrawingMode(.invisible)
    draw("CONTROL LABEL", into: context, x: 100, y: 622)
    context.endPDFPage()
    context.closePDF()
    return (storage as Data, crop)
  }
}
#endif

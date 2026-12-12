import FolioOntology
import Foundation
import Testing
@testable import FolioKnowledge
@testable import FolioKnowledgeApple

@Suite struct PersonalKnowledgeWorkflowTests {
  @Test func personalCreationSurvivesReopenWithoutWeakeningQuotedInput() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    let concept = personal("recall", name: "회상 연습")
    let conceptPlan = try await f.workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeConcept(conceptPlan)
    let thought = WikiKnowledgeAssertion(id: "thought",
      statement: .init(text: "내가 다시 설명할 수 있으면 이해한 것이다.", citations: [], origin: .unquoted),
      conceptIDs: ["recall"], evidence: [], form: .text, provenance: .init(origin: .userAuthored))
    let plan = try await f.workspace.prepareKnowledgeAssertion(thought, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeAssertion(plan)
    let invalidQuote = WikiKnowledgeAssertion(id: "forged",
      statement: .init(text: "근거 없는 인용", citations: []), evidence: [],
      provenance: .init(origin: .userAuthored))
    await #expect(throws: WikiError.self) {
      try await f.workspace.prepareKnowledgeAssertion(invalidQuote, operationID: UUID())
    }
    #expect(throws: WikiError.self) { try WikiKnowledgeAssertion.decodeInput(JSONEncoder().encode(thought)) }
    await f.workspace.close()
    let reopened = try WikiWorkspace(root: f.root, localStateDirectory: f.base.appendingPathComponent("State"))
    #expect(try await reopened.readKnowledgeConcept(id: "recall").concept == concept)
    #expect(try await reopened.readKnowledgeAssertion(id: "thought").assertion == thought)
    let status = try await reopened.knowledgeAssertionOperationStatus(operationID: plan.operationID)
    #expect(status.operation.state == .committed && status.currentness == .notApplicable)
    #expect(try await reopened.executeKnowledgeAssertion(plan).sourceRevision == plan.resultRevision)
    await reopened.close()
  }

  @Test func anAdditionalConceptFindsTheClaimWithoutBecomingAnEndpoint() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await installProfile(in: f)
    for id in ["a", "b", "topic"] { try await save(personal(id, name: id), in: f) }
    let claim = WikiKnowledgeAssertion(id: "ab",
      statement: .init(text: "주제와 관련된 분류", citations: [], origin: .unquoted),
      polarity: .affirmed, conceptIDs: ["a", "b", "topic"], evidence: [],
      form: .binary(subject: ref("a"), predicateID: "urn:folio:predicate:broader", object: .node(ref("b"))),
      provenance: .init(origin: .userAuthored))
    _ = try await saveRelation(claim, in: f)
    let context = try await f.workspace.knowledgeContext("topic")
    #expect(context.complete && context.claims.map(\.id) == ["ab"])
    #expect(context.relations.isEmpty && context.inferences.isEmpty && context.classification.isEmpty)
    await f.workspace.close()
  }

  @Test func typedRelationsRejectWrongKindsCyclesAndStaleReview() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await installProfile(in: f)
    for id in ["a", "b", "c"] { try await save(personal(id, name: id), in: f) }
    try await save(personal("class", name: "학습 실험", kind: .class), in: f)
    let wrongKind = relation("wrong", "a", "class", predicate: "subclassOf")
    let wrongReview = try await f.workspace.knowledgeGraphReview(for: wrongKind)
    await #expect(throws: WikiError.self) {
      try await f.workspace.prepareKnowledgeAssertion(wrongKind, graphReview: wrongReview, operationID: UUID())
    }
    _ = try await saveRelation(relation("ab", "a", "b"), in: f)
    let cycle = relation("ba", "b", "a")
    let cycleReview = try await f.workspace.knowledgeGraphReview(for: cycle)
    await #expect(throws: WikiError.self) {
      try await f.workspace.prepareKnowledgeAssertion(cycle, graphReview: cycleReview, operationID: UUID())
    }
    let bc = relation("bc", "b", "c")
    let review = try await f.workspace.knowledgeGraphReview(for: bc)
    let prepared = try await f.workspace.prepareKnowledgeAssertion(bc, graphReview: review, operationID: UUID())
    let b = try await f.workspace.readKnowledgeConcept(id: "b")
    let edited = personal("b", name: "바뀐 이름")
    let edit = try await f.workspace.prepareKnowledgeConcept(edited, relativePath: b.relativePath,
      expectedRevision: b.revision, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeConcept(edit)
    await #expect(throws: WikiError.changedSource) { try await f.workspace.executeKnowledgeAssertion(prepared) }
    await #expect(throws: WikiError.changedSource) {
      try await f.workspace.prepareKnowledgeAssertion(bc, graphReview: review, operationID: UUID())
    }
    await f.workspace.close()
  }

  @Test func relationPreflightRejectsInvalidInitialInputWithoutSourceOrOperationEffects() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    for id in ["a", "b"] { try await save(personal(id, name: id), in: f) }
    let b = try await f.workspace.readKnowledgeConcept(id: "b")
    let retirement = try await f.workspace.prepareKnowledgeRetirement(ref("b"), expectedRevision: b.revision, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeConcept(retirement)
    let a = try await f.workspace.readKnowledgeConcept(id: "a")
    let retired = try await f.workspace.readKnowledgeConcept(id: "b")
    let beforeSource = try preflightSourceFiles(f.root)
    let beforeOperations = try await preflightOperationFiles(f.workspace)
    let selfHierarchy = WikiKnowledgeAssertion(id: "self-hierarchy",
      statement: .init(text: "내 계층", citations: [], origin: .unquoted), polarity: .affirmed,
      conceptIDs: ["a"], evidence: [], form: .binary(subject: ref("a"), predicateID: "urn:folio:predicate:broader",
        object: .node(ref("a"))), provenance: .init(origin: .userAuthored))
    await #expect(throws: WikiError.self) {
      try await f.workspace.validateKnowledgeRelation(selfHierarchy, candidateProfile: .personal,
        expectedSchemaRevision: nil, expectedEndpointRevisions: ["a": a.revision])
    }
    await #expect(throws: WikiError.self) {
      try await f.workspace.validateKnowledgeRelation(relation("retired-link", "a", "b"), candidateProfile: .personal,
        expectedSchemaRevision: nil, expectedEndpointRevisions: ["a": a.revision, "b": retired.revision])
    }
    // Associative self references are not hierarchy cycles in this profile.
    let related = WikiKnowledgeAssertion(id: "self-related",
      statement: selfHierarchy.statement, polarity: .affirmed, conceptIDs: ["a"], evidence: [],
      form: .binary(subject: ref("a"), predicateID: "urn:folio:predicate:related", object: .node(ref("a"))),
      provenance: .init(origin: .userAuthored))
    let review = try await f.workspace.validateKnowledgeRelation(related, candidateProfile: .personal,
      expectedSchemaRevision: nil, expectedEndpointRevisions: ["a": a.revision])
    #expect(review.schemaRevision == nil && review.endpointRevisions == ["a": a.revision])
    #expect(review.predicateSemanticDigest == (try OntologyProfile.personal.predicate(id: "urn:folio:predicate:related")?
      .semanticDigest(profileID: OntologyProfile.personalID)))
    await #expect(throws: WikiError.changedSource) {
      try await f.workspace.validateKnowledgeRelation(related, candidateProfile: .personal,
        expectedSchemaRevision: nil, expectedEndpointRevisions: ["a": String(repeating: "0", count: 64)])
    }
    #expect(try preflightSourceFiles(f.root) == beforeSource)
    #expect(try await preflightOperationFiles(f.workspace) == beforeOperations)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("_ontology.md").path))
    await f.workspace.close()
  }

  @Test(arguments: [false, true]) func candidateProfileChecksRelationsThatItWouldReactivate(installedPartialProfile: Bool) async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await installProfile(in: f)
    for id in ["a", "b"] { try await save(personal(id, name: id), in: f) }
    _ = try await saveRelation(relation("ab", "a", "b"), in: f)
    try FileManager.default.removeItem(at: f.root.appendingPathComponent("_ontology.md"))
    if installedPartialProfile {
      let partial = OntologyProfile(predicates: OntologyProfile.personal.predicates.filter { $0.id != "urn:folio:predicate:broader" })
      let plan = try await f.workspace.prepareKnowledgeProfile(partial, expectedRevision: nil, operationID: UUID())
      _ = try await f.workspace.executeKnowledgeProfile(plan)
    }
    let schema = try await f.workspace.readKnowledgeProfile()
    let a = try await f.workspace.readKnowledgeConcept(id: "a")
    let b = try await f.workspace.readKnowledgeConcept(id: "b")
    let beforeSource = try preflightSourceFiles(f.root)
    let beforeOperations = try await preflightOperationFiles(f.workspace)
    await #expect(throws: WikiError.self) {
      try await f.workspace.validateKnowledgeRelation(relation("ba", "b", "a"), candidateProfile: .personal,
        expectedSchemaRevision: schema.revision, expectedEndpointRevisions: ["a": a.revision, "b": b.revision])
    }
    #expect(try preflightSourceFiles(f.root) == beforeSource)
    #expect(try await preflightOperationFiles(f.workspace) == beforeOperations)
    await f.workspace.close()
  }

  @Test func aliasPreservesCommittedRelationsWhileDefinitionChangeRequiresReview() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    let w = f.workspace
    try await installProfile(in: f)
    for id in ["a", "b", "c"] { try await save(personal(id, name: id), in: f) }
    let ab = try await saveRelation(relation("ab", "a", "b"), in: f)
    _ = try await saveRelation(relation("bc", "b", "c"), in: f)
    func edit(_ definition: String) async throws {
      let old = try await w.readKnowledgeConcept(id: "b")
      let value = WikiKnowledgeConcept(id: "b", labels: [.init(language: "ko", preferred: "b", aliases: ["중간"])],
        mentions: [], nodeKind: .concept, definition: .init(text: definition, citations: [], origin: .unquoted),
        provenance: .init(origin: .userAuthored))
      let plan = try await w.prepareKnowledgeConcept(value, relativePath: old.relativePath,
        expectedRevision: old.revision, operationID: UUID())
      _ = try await w.executeKnowledgeConcept(plan)
    }
    try await edit("내 정의")
    #expect(try await w.knowledgeContext("중간").concept?.id == "b")
    #expect(try await w.readKnowledgeAssertion(id: "ab").assertion.id == "ab")
    #expect(try await w.knowledgeAssertionOperationStatus(operationID: ab.operationID).currentness == .notApplicable)
    #expect(try await w.knowledgeContext("a").inferences.map(\.object.id) == ["c"])
    try await edit("바뀐 정의")
    await #expect(throws: WikiError.changedSource) { try await w.readKnowledgeAssertion(id: "ab") }
    #expect(try await w.reviewKnowledgeAssertion(id: "ab").requiresConceptReview)
    #expect(try await w.knowledgeContext("a").inferences.isEmpty)
    await w.close()
  }

  @Test func changedDenialRemainsVisibleWithoutBlockingCurrentKnowledge() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await installProfile(in: f)
    for id in ["a", "b", "c"] { try await save(personal(id, name: id), in: f) }
    let w = f.workspace
    _ = try await saveRelation(relation("ab", "a", "b"), in: f)
    _ = try await saveRelation(relation("bc", "b", "c"), in: f)
    let header = "---\nid: original\n---\n# Original\n"
    try f.write(header + "A is not a kind of B.\n", path: "notes/source.md")
    let source = try #require(try await w.knowledgeInventory().sources.first)
    let evidence = try #require(try await w.knowledgeBlocks(for: source).evidence.first)
    let denial = WikiKnowledgeAssertion(id: "denial",
      statement: .init(text: evidence.text, citations: [.init(evidenceID: evidence.id, quote: evidence.text)]),
      polarity: .negated, conceptIDs: ["a", "b"], evidence: [.init(evidence: evidence)],
      form: relation("ab", "a", "b").form, provenance: .init(origin: .sourceSelection))
    _ = try await saveRelation(denial, in: f)
    let conflict = try await w.knowledgeContext("a")
    #expect(conflict.conflicts.first?.negated == [denial] && conflict.inferences.isEmpty)
    #expect(conflict.inventory?.disputedAssertionIDs == ["ab", "denial"])
    try f.write(header + "The denial was withdrawn.\n", path: "notes/source.md")
    let revised = try await w.knowledgeContext("a")
    #expect(revised.conflicts.isEmpty && revised.inventory?.disputedAssertionIDs.isEmpty == true)
    #expect(revised.relations.contains(denial) && revised.inventory?.recordCurrentness["denial"] == .changed)
    #expect(!revised.complete && revised.inferences.map(\.object.id) == ["c"])
    #expect(try await w.knowledgeContext("c").classification.map(\.subject.id) == ["b", "a"])
    await w.close()
  }

  @Test func shortPathStillChecksTheEntireCycleAfterDenialIsRetired() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await installProfile(in: f)
    for id in ["a", "b", "c", "d", "e"] { try await save(personal(id, name: id), in: f) }
    let w = f.workspace
    _ = try await saveRelation(relation("denial", "a", "b", polarity: .negated), in: f)
    for (s, t) in [("a", "b"), ("b", "c"), ("c", "d"), ("d", "e"), ("e", "a")] {
      _ = try await saveRelation(relation(s + t, s, t), in: f)
    }
    let denial = try await w.readKnowledgeAssertion(id: "denial")
    let retire = try await w.prepareKnowledgeRetirement(.init(kind: .assertion, recordID: "denial"),
      expectedRevision: denial.revision, operationID: UUID())
    _ = try await w.executeKnowledgeAssertion(retire)
    let result = try await w.knowledgeGraphPaths(from: ref("a"), to: ref("c"), maxDepth: 2)
    #expect(result.result.paths.isEmpty)
    #expect(result.validation.issues.contains { $0.kind == .hierarchyCycle && $0.assertionIDs.count == 5 })
    #expect(try await w.knowledgeContext("a").inferences.isEmpty)
    await w.close()
  }

  @Test func negativeAndConditionalRelationsCannotCreatePositiveClosure() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await installProfile(in: f)
    for id in ["a", "b", "c", "d"] { try await save(personal(id, name: id), in: f) }
    _ = try await saveRelation(relation("ab", "a", "b"), in: f)
    _ = try await saveRelation(relation("bc", "b", "c", polarity: .negated), in: f)
    _ = try await saveRelation(relation("bd", "b", "d", condition: "시험 준비 중에만"), in: f)
    let result = try await f.workspace.knowledgeGraphRelations(node: ref("a"))
    #expect(result.result.relations.contains { $0.object == ref("b") && $0.direct })
    #expect(!result.result.relations.contains { $0.object == ref("c") || $0.object == ref("d") })
    #expect(try await f.workspace.knowledgeGraphInventory().assertions.count == 3)
    await f.workspace.close()
  }

  @Test func schemaChangeBlocksPreparedWriteButHistoricalReceiptStillResolves() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await installProfile(in: f)
    for id in ["a", "b"] { try await save(personal(id, name: id), in: f) }
    let committed = try await saveRelation(relation("ab", "a", "b"), in: f)
    let next = relation("ab-next", "a", "b")
    let review = try await f.workspace.knowledgeGraphReview(for: next)
    let prepared = try await f.workspace.prepareKnowledgeAssertion(next, graphReview: review, operationID: UUID())
    let schema = try await f.workspace.readKnowledgeProfile()
    let predicates = OntologyProfile.personal.predicates.map { old in
      PredicateDefinition(id: old.id, label: "내 " + old.label, aliases: old.aliases,
        definition: old.definition, subjectKinds: old.subjectKinds, objectKinds: old.objectKinds, rule: old.rule)
    }
    let profilePlan = try await f.workspace.prepareKnowledgeProfile(.init(predicates: predicates),
      expectedRevision: schema.revision, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeProfile(profilePlan)
    await #expect(throws: WikiError.changedSource) { try await f.workspace.executeKnowledgeAssertion(prepared) }
    #expect(try await f.workspace.readKnowledgeAssertion(id: "ab").assertion.id == "ab")
    #expect(try await f.workspace.executeKnowledgeAssertion(committed).sourceRevision == committed.resultRevision)
    await f.workspace.close()
  }

  @Test func replacingNodeObjectWithValueFieldDoesNotRetainTheOldEndpointVariant() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    let schema = try await f.workspace.readKnowledgeProfile()
    let predicate = PredicateDefinition(id: "urn:mine:records", label: "기록한다",
      definition: "내가 대상 또는 값을 연결한다.", subjectKinds: [.concept], objectKinds: [.concept, .valueField])
    let profile = OntologyProfile(predicates: OntologyProfile.personal.predicates + [predicate])
    let profilePlan = try await f.workspace.prepareKnowledgeProfile(profile, expectedRevision: schema.revision, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeProfile(profilePlan)
    for id in ["a", "b"] { try await save(personal(id, name: id), in: f) }
    let original = WikiKnowledgeAssertion(id: "value-transition",
      statement: .init(text: "내 연결", citations: [], origin: .unquoted), polarity: .affirmed,
      conceptIDs: ["a", "b"], evidence: [],
      form: .binary(subject: ref("a"), predicateID: predicate.id, object: .node(ref("b"))),
      provenance: .init(origin: .userAuthored))
    _ = try await saveRelation(original, in: f)
    let before = try await f.workspace.readKnowledgeAssertion(id: original.id)
    let replacement = WikiKnowledgeAssertion(id: original.id,
      statement: original.statement, polarity: .affirmed, conceptIDs: ["a"],
      value: .init(text: "42", citations: [], origin: .unquoted), evidence: [],
      form: .binary(subject: ref("a"), predicateID: predicate.id, object: .valueField),
      provenance: original.provenance)
    let review = try await f.workspace.knowledgeGraphReview(for: replacement)
    let edit = try await f.workspace.prepareKnowledgeAssertion(replacement, relativePath: before.relativePath,
      expectedRevision: before.revision, graphReview: review, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeAssertion(edit)
    let saved = try await f.workspace.readKnowledgeAssertion(id: original.id)
    #expect(saved.assertion == replacement)
    #expect(saved.record.fields["form"]?.objectValue?["object"]?.objectValue?["node"] == nil)
    await f.workspace.close()
  }

  @Test func retirementPreservesAStaleDanglingClaimAndReusesItsReceipt() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await installProfile(in: f)
    for id in ["a", "b"] { try await save(personal(id, name: id), in: f) }
    try f.write("---\nid: source\n---\n# Source\nPractice connects these two ideas.\n", path: "notes/source.md")
    let answer = try await WikiKnowledgeQuery(workspace: f.workspace).answer("Practice", documentID: "source")
    let evidence = try #require(answer.evidence.first)
    let claim = WikiKnowledgeAssertion(id: "historical-link",
      statement: .init(text: evidence.text, citations: [.init(evidenceID: evidence.id, quote: evidence.text)]),
      polarity: .affirmed, conceptIDs: ["a", "b"], evidence: [.init(evidence: evidence)],
      form: .binary(subject: ref("a"), predicateID: "urn:folio:predicate:broader", object: .node(ref("b"))),
      provenance: .init(origin: .userAuthored))
    _ = try await saveRelation(claim, in: f)
    let legacy = WikiKnowledgeConcept(id: "legacy", labels: [.init(language: "ko", preferred: "출처 개념")], mentions: [.init(evidence: evidence)])
    try await save(legacy, in: f)
    let legacyRecord = try await f.workspace.readKnowledgeConcept(id: legacy.id)
    let legacyURL = f.root.appendingPathComponent(legacyRecord.relativePath)
    let legacyBefore = Data(String(decoding: try Data(contentsOf: legacyURL), as: UTF8.self)
      .replacingOccurrences(of: "# 출처 개념", with: "# 예전부터 보관한 제목").utf8)
    try legacyBefore.write(to: legacyURL)
    let original = try await f.workspace.readKnowledgeAssertion(id: claim.id)
    let url = f.root.appendingPathComponent(original.relativePath)
    var fields = original.record.fields
    fields["privateHistory"] = .object(["keep": .string("unchanged")])
    let before = try WikiOntologyRecord.replacingRecord(in: Data(contentsOf: url), with: .init(fields: fields))
    try before.write(to: url)
    let staleSource = Data("---\nid: source\n---\n# Source\nA revised original.\n".utf8)
    try staleSource.write(to: f.root.appendingPathComponent("notes/source.md"))
    try FileManager.default.removeItem(at: f.root.appendingPathComponent("notes/b.md"))

    let reference = RecordReference(kind: .assertion, recordID: claim.id)
    let plan = try await f.workspace.prepareKnowledgeRetirement(reference,
      expectedRevision: SourceDigest.sha256(before), operationID: UUID())
    let first = try await f.workspace.executeKnowledgeAssertion(plan)
    let after = try Data(contentsOf: url)
    fields["state"] = .string("retired"); fields["schemaVersion"] = .number("2")
    #expect(after == (try WikiOntologyRecord.replacingRecord(in: before, with: .init(fields: fields))))
    let node = try await f.workspace.knowledgeGraphNode(reference)
    guard case .assertion(let retired) = node.record else { throw WikiError.changedSource }
    #expect(retired.assertion == claim.withState(.retired))
    #expect(retired.record.fields["privateHistory"] == fields["privateHistory"])
    let status = try await f.workspace.knowledgeAssertionOperationStatus(operationID: plan.operationID)
    #expect(status.operation.state == .committed && status.sourceObserved)
    #expect(try await f.workspace.executeKnowledgeAssertion(plan).sourceRevision == first.sourceRevision)
    #expect(try Data(contentsOf: url) == after)
    #expect(try Data(contentsOf: f.root.appendingPathComponent("notes/source.md")) == staleSource)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("notes/b.md").path))
    let legacyPlan = try await f.workspace.prepareKnowledgeRetirement(ref(legacy.id),
      expectedRevision: SourceDigest.sha256(legacyBefore), operationID: UUID())
    _ = try await f.workspace.executeKnowledgeConcept(legacyPlan)
    let legacyNode = try await f.workspace.knowledgeGraphNode(ref(legacy.id))
    guard case .concept(let historicalConcept) = legacyNode.record else { throw WikiError.changedSource }
    #expect(historicalConcept.concept == legacy.withState(.retired))
    #expect(String(decoding: try Data(contentsOf: legacyURL), as: UTF8.self).contains("# 예전부터 보관한 제목"))
    await f.workspace.close()
  }

  @Test func retirementStillRejectsAConcurrentOwnRecordEdit() async throws {
    let f = try KnowledgeFixture(); defer { f.remove() }
    try await save(personal("mine", name: "내 개념"), in: f)
    let record = try await f.workspace.readKnowledgeConcept(id: "mine")
    let plan = try await f.workspace.prepareKnowledgeRetirement(ref("mine"), expectedRevision: record.revision, operationID: UUID())
    let url = f.root.appendingPathComponent(record.relativePath)
    let changed = try Data(contentsOf: url) + Data("\n내가 추가한 내용\n".utf8)
    try changed.write(to: url)
    await #expect(throws: WikiError.changedSource) { try await f.workspace.executeKnowledgeConcept(plan) }
    #expect(try Data(contentsOf: url) == changed)
    #expect(try await f.workspace.knowledgeConceptOperationStatus(operationID: plan.operationID).operation.state != .committed)
    await f.workspace.close()
  }

  private func ref(_ id: String) -> RecordReference { .init(kind: .concept, recordID: id) }

  private func preflightSourceFiles(_ root: URL) throws -> [String: Data] {
    let entries = try #require(FileManager.default.enumerator(at: root,
      includingPropertiesForKeys: [.isRegularFileKey]))
    var files: [String: Data] = [:]
    for case let url as URL in entries where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
      files[String(url.path.dropFirst(root.path.count + 1))] = try Data(contentsOf: url)
    }
    return files
  }

  private func preflightOperationFiles(_ workspace: WikiWorkspace) async throws -> [String: Data] {
    let receipts = await workspace.receiptDirectory
    let state = receipts.deletingLastPathComponent()
    var files: [String: Data] = [:]
    for directory in [receipts, state.appendingPathComponent("ConceptOperations"), state.appendingPathComponent("KnowledgeOperations")] {
      guard FileManager.default.fileExists(atPath: directory.path) else { continue }
      for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
        files[directory.lastPathComponent + "/" + name] = try Data(contentsOf: directory.appendingPathComponent(name))
      }
    }
    return files
  }
  private func personal(_ id: String, name: String, kind: ConceptKind = .concept) -> WikiKnowledgeConcept {
    .init(id: id, labels: [.init(language: "ko", preferred: name, aliases: [name + " alias"])], mentions: [],
      nodeKind: kind, definition: .init(text: "내 정의", citations: [], origin: .unquoted), provenance: .init(origin: .userAuthored))
  }
  private func relation(_ id: String, _ from: String, _ to: String, predicate: String = "broader",
    polarity: AssertionPolarity = .affirmed, condition: String? = nil
  ) -> WikiKnowledgeAssertion {
    .init(id: id, statement: .init(text: "내가 연결한 관계", citations: [], origin: .unquoted),
      polarity: polarity, conceptIDs: [from, to],
      conditions: condition.map { [.init(text: $0, citations: [], origin: .unquoted)] } ?? [],
      evidence: [], form: .binary(subject: ref(from), predicateID: "urn:folio:predicate:" + predicate, object: .node(ref(to))),
      provenance: .init(origin: .userAuthored))
  }
  private func save(_ concept: WikiKnowledgeConcept, in f: KnowledgeFixture) async throws {
    let plan = try await f.workspace.prepareKnowledgeConcept(concept, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeConcept(plan)
  }
  private func installProfile(in f: KnowledgeFixture) async throws {
    let schema = try await f.workspace.readKnowledgeProfile()
    let plan = try await f.workspace.prepareKnowledgeProfile(.personal, expectedRevision: schema.revision, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeProfile(plan)
  }
  private func saveRelation(_ assertion: WikiKnowledgeAssertion, in f: KnowledgeFixture) async throws -> WikiPreparedEdit {
    let review = try await f.workspace.knowledgeGraphReview(for: assertion)
    let plan = try await f.workspace.prepareKnowledgeAssertion(assertion, graphReview: review, operationID: UUID())
    _ = try await f.workspace.executeKnowledgeAssertion(plan)
    return plan
  }
}

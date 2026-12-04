import Foundation
import Testing
import FolioKnowledge

struct KnowledgeGraphRulesTests {
  private let revision = String(repeating: "a", count: 64)

  @Test func relationCodecAndMeaningKeepPresentationSeparateFromSemantics() throws {
    #expect(throws: WikiError.self) { try WikiKnowledgeProvenance(origin: .modelProposal).validated() }
    #expect(throws: WikiError.self) {
      try WikiKnowledgeProvenance(origin: .userAuthored, providerID: "model.v1", inputDigest: revision).validated()
    }
    _ = try WikiKnowledgeProvenance(origin: .modelProposal, providerID: "model.v1", inputDigest: revision).validated()
    let subject = ref("retrieval")
    let form = WikiKnowledgeAssertionForm.binary(subject: subject,
      predicateID: "urn:folio:predicate:broader", object: .node(ref("learning")))
    let bytes = try JSONEncoder().encode(form)
    #expect(try JSONDecoder().decode(WikiKnowledgeAssertionForm.self, from: bytes) == form)
    let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(json["kind"] as? String == "binary")
    #expect((json["subject"] as? [String: String])?["recordID"] == "retrieval")
    let original = try #require(WikiKnowledgeProfile.personal.predicate(id: "urn:folio:predicate:broader"))
    let renamed = WikiKnowledgePredicateDefinition(id: original.id, label: "더 넓은 개념", aliases: ["상위"],
      definition: original.definition, subjectKinds: original.subjectKinds, objectKinds: original.objectKinds, rule: original.rule)
    #expect(try original.semanticDigest(profileID: WikiKnowledgeProfile.personalID)
      == renamed.semanticDigest(profileID: WikiKnowledgeProfile.personalID))
    _ = try WikiKnowledgeProfile(predicates: [renamed]).validated()
    let changed = WikiKnowledgePredicateDefinition(id: original.id, label: original.label,
      definition: "주어의 원인을 목적어로 연결한다.", subjectKinds: [.concept], objectKinds: [.concept], rule: original.rule)
    #expect(throws: WikiError.self) { try WikiKnowledgeProfile(predicates: [changed]).validated() }
    let custom = WikiKnowledgePredicateDefinition(id: "urn:folio:predicate:uses-in", label: "활용한다",
      definition: "이 방법을 해당 개인 작업에 활용한다.", subjectKinds: [.concept], objectKinds: [.individual])
    _ = try WikiKnowledgeProfile(predicates: [custom]).validated()
    let transitiveCustom = WikiKnowledgePredicateDefinition(id: "urn:mine:causes", label: "원인",
      definition: "원인으로 연결한다.", subjectKinds: [.concept], objectKinds: [.concept], rule: .broaderReachable)
    #expect(throws: WikiError.self) { try WikiKnowledgeProfile(predicates: [transitiveCustom]).validated() }
  }

  @Test(arguments: [false, true]) func ontologyPatchPreservesUnrelatedBytesAndRejectsUnknownMeaning(flow: Bool) throws {
    let profile = WikiKnowledgeProfile.personal
    let initial: String
    if flow {
      initial = "---\r\n{kind: ontology, types: {}, relations: {}, extra: 'keep me'} # root comment\r\n---\r\n# Body\r\n사용자 원문\r\n"
    } else {
      let knowledge = try profile.frontmatterSection().replacingOccurrences(of: "knowledge:\n", with: "knowledge:\n  # retained profile comment\n")
      initial = ("---\nkind: ontology\ntypes: {}\nrelations: {}\nextra: 'keep me' # unchanged\n" + knowledge
        + "---\n# Body\n사용자 원문\n").replacingOccurrences(of: "\n", with: "\r\n")
    }
    let custom = WikiKnowledgePredicateDefinition(id: "urn:mine:uses", label: "활용한다",
      definition: "이 개념을 개인 대상에서 활용한다.", subjectKinds: [.concept], objectKinds: [.individual])
    let updatedProfile = WikiKnowledgeProfile(predicates: profile.predicates + [custom])
    let updated = try WikiOntology.replacingKnowledgeProfile(in: Data(initial.utf8), with: updatedProfile)
    let text = String(decoding: updated, as: UTF8.self)
    #expect(try WikiOntology(bytes: updated).knowledgeProfile == updatedProfile)
    #expect(text.hasSuffix("---\r\n# Body\r\n사용자 원문\r\n"))
    #expect(text.contains("extra: 'keep me'"))
    #expect(text.contains(flow ? "# root comment" : "# unchanged"))
    if !flow { #expect(text.contains("# retained profile comment")) }
    let unknown = Data("---\nkind: ontology\ntypes: {}\nrelations: {}\nknowledge: {schemaVersion: 9, profileID: future, predicates: []}\n---\nkeep\n".utf8)
    let old = try WikiOntology(bytes: unknown)
    #expect(old.knowledgeProfileDiagnostic != nil)
    #expect(old.types.isEmpty)
    #expect(throws: WikiError.self) { try WikiOntology.replacingKnowledgeProfile(in: unknown, with: profile) }
  }

  @Test func fixedRulesKeepConceptsClassesAndAuthorInterpretationsDistinct() throws {
    let vertices = [vertex("a"), vertex("b"), vertex("c"), vertex("A", kind: .class),
      vertex("B", kind: .class), vertex("x", kind: .individual), assertionVertex("s1"), assertionVertex("s2"), assertionVertex("s3")]
    let broader = try [edge("ab", "a", "b", "broader"), edge("bc", "b", "c", "broader")]
    let concepts = WikiKnowledgeGraphRules(profile: .personal, vertices: vertices, edges: broader)
    let result = try concepts.paths(from: ref("a"), to: ref("c"))
    #expect(result.complete)
    #expect(result.paths.count == 1)
    #expect(result.paths.first?.derived == true)
    #expect(result.paths.first?.steps.map(\.assertionID) == ["ab", "bc"])
    let classEdges = try [edge("xA", "x", "A", "instanceOf"), edge("AB", "A", "B", "subclassOf")]
    let classes = WikiKnowledgeGraphRules(profile: .personal, vertices: vertices, edges: classEdges)
    let inherited = try classes.relations(from: ref("x"))
    let parent = try #require(inherited.relations.first { $0.object == ref("B") })
    #expect(parent.predicateID == "urn:folio:predicate:instanceOf")
    #expect(!parent.direct)
    #expect(parent.proof.map(\.assertionID) == ["xA", "AB"])
    let associative = try [edge("rAB", "a", "b", "related"), edge("rBC", "b", "c", "related")]
    let related = WikiKnowledgeGraphRules(profile: .personal, vertices: vertices, edges: associative)
    #expect(try related.paths(from: ref("a"), to: ref("c")).paths.isEmpty)
    let reverse = try related.paths(from: ref("b"), to: ref("a"))
    #expect(reverse.paths.first?.steps.first?.reversed == true)
    let support = try [edge("s12", ref("s1", .assertion), ref("s2", .assertion), "supports"),
      edge("s23", ref("s2", .assertion), ref("s3", .assertion), "supports")]
    #expect(try WikiKnowledgeGraphRules(profile: .personal, vertices: vertices, edges: support)
      .paths(from: ref("s1", .assertion), to: ref("s3", .assertion)).paths.isEmpty)
  }

  @Test func invalidCyclesChangedMeaningsAndBoundedChecksCannotCertifyAcyclicity() throws {
    let vertices = [vertex("a"), vertex("b"), vertex("c")]
    let cycle = try [edge("ab", "a", "b", "broader"), edge("ba", "b", "a", "broader")]
    let rules = WikiKnowledgeGraphRules(profile: .personal, vertices: vertices, edges: cycle)
    let validation = try rules.validate()
    #expect(!validation.valid)
    #expect(validation.complete)
    #expect(validation.issues.contains { $0.kind == .hierarchyCycle })
    #expect(try rules.relations(from: ref("a")).relations.allSatisfy(\.direct))
    let incomplete = try rules.validate(maximumWork: 2)
    #expect(!incomplete.complete && incomplete.truncated && !incomplete.valid)
    #expect(incomplete.work <= 2)
    let conflict = try [edge("ab", "a", "b", "broader"), edge("bc", "b", "c", "broader"),
      edge("ac", "a", "c", "related")]
    let conflictReport = try WikiKnowledgeGraphRules(profile: .personal, vertices: vertices, edges: conflict).validate()
    let relatedIssue = try #require(conflictReport.issues.first { $0.kind == .relatedHierarchyConflict })
    #expect(Set(relatedIssue.assertionIDs) == ["ac", "ab", "bc"])
    let inactive = try [edge("ab", "a", "b", "broader", eligible: false), edge("bc", "b", "c", "broader")]
    #expect(try WikiKnowledgeGraphRules(profile: .personal, vertices: vertices, edges: inactive)
      .paths(from: ref("a"), to: ref("c")).paths.isEmpty)
    let stale = WikiKnowledgeGraphEdge(assertionID: "old", revision: revision, subject: ref("a"),
      predicateID: "urn:folio:predicate:broader", object: .node(ref("b")),
      predicateSemanticDigest: String(repeating: "0", count: 64), eligibleForInference: true)
    #expect(try WikiKnowledgeGraphRules(profile: .personal, vertices: vertices, edges: [stale])
      .validate().issues.contains { $0.kind == .changedMeaning })
  }

  private func ref(_ id: String, _ kind: WikiKnowledgeNodeReference.Kind = .concept) -> WikiKnowledgeNodeReference {
    .init(kind: kind, recordID: id)
  }
  private func vertex(_ id: String, kind: WikiKnowledgeNodeKind = .concept) -> WikiKnowledgeGraphVertex {
    .init(reference: ref(id), nodeKind: kind, revision: revision)
  }
  private func assertionVertex(_ id: String) -> WikiKnowledgeGraphVertex {
    .init(reference: ref(id, .assertion), nodeKind: nil, revision: revision)
  }
  private func edge(_ id: String, _ subject: String, _ object: String, _ predicate: String,
    eligible: Bool = true) throws -> WikiKnowledgeGraphEdge {
    try edge(id, ref(subject), ref(object), predicate, eligible: eligible)
  }
  private func edge(_ id: String, _ subject: WikiKnowledgeNodeReference, _ object: WikiKnowledgeNodeReference,
    _ predicate: String, eligible: Bool = true) throws -> WikiKnowledgeGraphEdge {
    let predicateID = "urn:folio:predicate:" + predicate
    let definition = try #require(WikiKnowledgeProfile.personal.predicate(id: predicateID))
    return .init(assertionID: id, revision: revision, subject: subject, predicateID: predicateID, object: .node(object),
      predicateSemanticDigest: try definition.semanticDigest(profileID: WikiKnowledgeProfile.personalID), eligibleForInference: eligible)
  }
}

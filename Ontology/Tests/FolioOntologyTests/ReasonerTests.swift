import Foundation
import Testing
import FolioOntology

struct ReasonerTests {
  private let revision = String(repeating: "a", count: 64)

  @Test func relationCodecAndMeaningKeepPresentationSeparateFromSemantics() throws {
    let subject = ref("retrieval")
    let form = AssertionForm.binary(subject: subject,
      predicateID: "urn:folio:predicate:broader", object: .node(ref("learning")))
    let bytes = try JSONEncoder().encode(form)
    #expect(try JSONDecoder().decode(AssertionForm.self, from: bytes) == form)
    let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(json["kind"] as? String == "binary")
    #expect((json["subject"] as? [String: String])?["recordID"] == "retrieval")
    let original = try #require(OntologyProfile.personal.predicate(id: "urn:folio:predicate:broader"))
    let renamed = PredicateDefinition(id: original.id, label: "더 넓은 개념", aliases: ["상위"],
      definition: original.definition, subjectKinds: original.subjectKinds, objectKinds: original.objectKinds, rule: original.rule)
    #expect(try original.semanticDigest(profileID: OntologyProfile.personalID)
      == renamed.semanticDigest(profileID: OntologyProfile.personalID))
    _ = try OntologyProfile(predicates: [renamed]).validated()
    let changed = PredicateDefinition(id: original.id, label: original.label,
      definition: "주어의 원인을 목적어로 연결한다.", subjectKinds: [.concept], objectKinds: [.concept], rule: original.rule)
    #expect(throws: OntologyError.self) { try OntologyProfile(predicates: [changed]).validated() }
    let custom = PredicateDefinition(id: "urn:folio:predicate:uses-in", label: "활용한다",
      definition: "이 방법을 해당 개인 작업에 활용한다.", subjectKinds: [.concept], objectKinds: [.individual])
    _ = try OntologyProfile(predicates: [custom]).validated()
    let transitiveCustom = PredicateDefinition(id: "urn:mine:causes", label: "원인",
      definition: "원인으로 연결한다.", subjectKinds: [.concept], objectKinds: [.concept], rule: .broaderReachable)
    #expect(throws: OntologyError.self) { try OntologyProfile(predicates: [transitiveCustom]).validated() }
  }

  @Test func fixedRulesKeepConceptsClassesAndAuthorInterpretationsDistinct() throws {
    let vertices = [vertex("a"), vertex("b"), vertex("c"), vertex("A", kind: .class),
      vertex("B", kind: .class), vertex("x", kind: .individual), assertionVertex("s1"), assertionVertex("s2"), assertionVertex("s3")]
    let broader = try [edge("ab", "a", "b", "broader"), edge("bc", "b", "c", "broader")]
    let concepts = Reasoner(profile: .personal, nodes: vertices, premises: broader)
    let result = try concepts.paths(from: ref("a"), to: ref("c"))
    #expect(result.complete)
    #expect(result.paths.count == 1)
    #expect(result.paths.first?.derived == true)
    #expect(result.paths.first?.steps.map(\.assertionID) == ["ab", "bc"])
    let classEdges = try [edge("xA", "x", "A", "instanceOf"), edge("AB", "A", "B", "subclassOf")]
    let classes = Reasoner(profile: .personal, nodes: vertices, premises: classEdges)
    let inherited = try classes.relations(from: ref("x"))
    let parent = try #require(inherited.relations.first { $0.object == ref("B") })
    #expect(parent.predicateID == "urn:folio:predicate:instanceOf")
    #expect(!parent.direct)
    #expect(parent.proof.map(\.assertionID) == ["xA", "AB"])
    let members = try classes.neighborhood(from: ref("B"), maximumDepth: 2, includeClassification: true)
    #expect(members.result.relations.isEmpty && members.classification.complete)
    #expect(members.classification.relations.map(\.subject) == [ref("A"), ref("x")])
    #expect(members.classification.relations.last == parent)
    let shallow = try classes.neighborhood(from: ref("B"), maximumDepth: 1, includeClassification: true)
    #expect(shallow.classification.truncated && shallow.classification.relations.map(\.subject) == [ref("A")])
    let narrower = try concepts.neighborhood(from: ref("c"), maximumDepth: 2, includeClassification: true)
    #expect(narrower.classification.relations.last?.proof == result.paths.first?.steps)
    let associative = try [edge("rAB", "a", "b", "related"), edge("rBC", "b", "c", "related")]
    let related = Reasoner(profile: .personal, nodes: vertices, premises: associative)
    #expect(try related.neighborhood(from: ref("b"), maximumDepth: 2, includeClassification: true)
      .classification.relations.isEmpty)
    #expect(try related.paths(from: ref("a"), to: ref("c")).paths.isEmpty)
    let reverse = try related.paths(from: ref("b"), to: ref("a"))
    #expect(reverse.paths.first?.steps.first?.reversed == true)
    let support = try [edge("s12", ref("s1", .assertion), ref("s2", .assertion), "supports"),
      edge("s23", ref("s2", .assertion), ref("s3", .assertion), "supports")]
    #expect(try Reasoner(profile: .personal, nodes: vertices, premises: support)
      .paths(from: ref("s1", .assertion), to: ref("s3", .assertion)).paths.isEmpty)
  }

  @Test func contradictionsRespectDirectionQualifiersAndUncertainty() throws {
    let related = try #require(OntologyProfile.personal.predicate(id: "urn:folio:predicate:related"))
    let broader = try #require(OntologyProfile.personal.predicate(id: "urn:folio:predicate:broader"))
    func statement(_ a: String, _ b: String, _ predicate: PredicateDefinition, _ edition: String) -> Proposition {
      Proposition(subject: ref(a), predicate: predicate, object: .node(ref(b)), edition: edition)
    }
    let claims: [(Proposition, AssertionPolarity)] = [
      (statement("a", "b", related, "1"), .affirmed), (statement("b", "a", related, "1"), .negated),
      (statement("b", "a", related, "2"), .negated), (statement("a", "b", related, "1"), .unspecified),
      (statement("a", "b", broader, "1"), .affirmed), (statement("b", "a", broader, "1"), .negated)
    ]
    let conflicts = Conflict.detect(in: Array(claims.indices)) { claims[$0] }
    #expect(conflicts.count == 1 && conflicts.first?.affirmed == [0] && conflicts.first?.negated == [1])
    let positive = try edge("ab", "a", "b", "related")
    let negative = RelationPremise(assertionID: "ba", revision: "r2", subject: ref("b"), predicateID: related.id,
      object: .node(ref("a")), predicateSemanticDigest: positive.predicateSemanticDigest, polarity: .negated)
    let rules = Reasoner(nodes: [vertex("a"), vertex("b")], premises: [positive, negative])
    #expect(try rules.validate().issues.first?.kind == .contradiction)
    #expect(try rules.relations(from: ref("a")).relations.isEmpty)
    #expect(try rules.relations(from: ref("b")).relations.isEmpty)
  }

  @Test func deniedHierarchyConclusionIsExcludedInBothDirections() throws {
    let vertices = [vertex("x", kind: .individual), vertex("A", kind: .class),
      vertex("B", kind: .class), vertex("C", kind: .class)]
    let denial = try edge("notXB", "x", "B", "instanceOf")
    let edges = try [edge("xA", "x", "A", "instanceOf"), edge("AB", "A", "B", "subclassOf"),
      edge("BC", "B", "C", "subclassOf"),
      RelationPremise(assertionID: denial.assertionID, revision: revision, subject: denial.subject,
        predicateID: denial.predicateID, object: denial.object, predicateSemanticDigest: denial.predicateSemanticDigest,
        polarity: .negated)]
    let rules = Reasoner(profile: .personal, nodes: vertices, premises: edges)
    let parents = try rules.relations(from: ref("x"))
    #expect(!parents.complete && parents.relations.map(\.object) == [ref("A")])
    let children = try rules.neighborhood(from: ref("C"), maximumDepth: 3, includeClassification: true).classification
    #expect(!children.complete && children.relations.map(\.subject) == [ref("B"), ref("A")])
    #expect(try rules.paths(from: ref("x"), to: ref("C")).paths.isEmpty)
  }

  @Test func invalidCyclesChangedMeaningsAndBoundedChecksCannotCertifyAcyclicity() throws {
    let vertices = [vertex("a"), vertex("b"), vertex("c")]
    let cycle = try [edge("ab", "a", "b", "broader"), edge("ba", "b", "a", "broader")]
    let rules = Reasoner(profile: .personal, nodes: vertices, premises: cycle)
    let validation = try rules.validate()
    #expect(!validation.valid)
    #expect(validation.complete)
    #expect(validation.issues.contains { $0.kind == .hierarchyCycle })
    #expect(try rules.relations(from: ref("a")).relations.allSatisfy(\.direct))
    #expect(try rules.neighborhood(from: ref("a"), maximumDepth: 2, includeClassification: true)
      .classification.relations.isEmpty)
    let incomplete = try rules.validate(maximumWork: 2)
    #expect(!incomplete.complete && incomplete.truncated && !incomplete.valid)
    #expect(incomplete.work <= 2)
    let conflict = try [edge("ab", "a", "b", "broader"), edge("bc", "b", "c", "broader"),
      edge("ac", "a", "c", "related")]
    let conflictReport = try Reasoner(profile: .personal, nodes: vertices, premises: conflict).validate()
    let relatedIssue = try #require(conflictReport.issues.first { $0.kind == .relatedHierarchyConflict })
    #expect(Set(relatedIssue.assertionIDs) == ["ac", "ab", "bc"])
    let inactive = try [edge("ab", "a", "b", "broader", eligible: false), edge("bc", "b", "c", "broader")]
    #expect(try Reasoner(profile: .personal, nodes: vertices, premises: inactive)
      .paths(from: ref("a"), to: ref("c")).paths.isEmpty)
    let stale = RelationPremise(assertionID: "old", revision: revision, subject: ref("a"),
      predicateID: "urn:folio:predicate:broader", object: .node(ref("b")),
      predicateSemanticDigest: String(repeating: "0", count: 64), polarity: .affirmed)
    #expect(try Reasoner(profile: .personal, nodes: vertices, premises: [stale])
      .validate().issues.contains { $0.kind == .changedMeaning })
  }

  @Test func overlappingCyclesExcludeEveryMemberRegardlessOfTraversalOrder() throws {
    let nodes = ["a", "b", "c", "d", "e"].map { vertex($0) }
    for (ab, ac) in [("1", "2"), ("2", "1")] {
      let edges = try [edge(ab, "a", "b", "broader"), edge(ac, "a", "c", "broader"),
        edge("ba", "b", "a", "broader"), edge("cb", "c", "b", "broader"),
        edge("cd", "c", "d", "broader"), edge("de", "d", "e", "broader")]
      let reasoner = Reasoner(nodes: nodes, premises: edges)
      let cycle = try #require(try reasoner.validate().issues.first { $0.kind == .hierarchyCycle })
      #expect(Set(cycle.assertionIDs) == [ab, ac, "ba", "cb"])
      let fromC = try reasoner.relations(from: ref("c"))
      #expect(fromC.relations.allSatisfy { $0.direct })
      #expect(Set(fromC.relations.map(\.object)) == [ref("b"), ref("d")])
      #expect(try reasoner.neighborhood(from: ref("e")).classification.relations.map(\.subject) == [ref("d")])
    }
  }

  @Test func relatedConflictBlocksEveryProofButKeepsIndependentBranches() throws {
    let nodes = ["a", "b", "c", "d", "e", "f"].map { vertex($0) }
    let edges = try [edge("ab", "a", "b", "broader"), edge("ac", "a", "c", "broader"),
      edge("bd", "b", "d", "broader"), edge("cd", "c", "d", "broader"),
      edge("be", "b", "e", "broader"), edge("df", "d", "f", "broader")]
    #expect(try Reasoner(nodes: nodes, premises: edges).paths(from: ref("a"), to: ref("d")).paths.count == 2)
    let rules = Reasoner(nodes: nodes, premises: edges + [try edge("mix", "d", "a", "related")])
    let validation = try rules.validate()
    let conflict = try #require(validation.issues.first { $0.kind == .relatedHierarchyConflict })
    #expect(Set(conflict.assertionIDs) == ["mix", "ab", "ac", "bd", "cd"])
    #expect(try rules.paths(from: ref("a"), to: ref("d")).paths.isEmpty)
    #expect(try rules.paths(from: ref("a"), to: ref("f")).paths.isEmpty)
    #expect(try rules.paths(from: ref("a"), to: ref("e")).paths.first?.steps.map(\.assertionID) == ["ab", "be"])
    let incoming = try rules.neighborhood(from: ref("f")).classification
    #expect(Set(incoming.relations.map(\.subject)) == [ref("d"), ref("b"), ref("c")])
    let limited = try rules.validate(maximumWork: validation.work - 1)
    #expect(limited.truncated && !limited.complete && limited.work == validation.work - 1)
  }

  @Test func validationChecksDeepHierarchiesInBothIDOrders() throws {
    let ids = (10...27).map(String.init)
    let nodes = ids.map { vertex($0) }
    for chain in [ids, Array(ids.reversed())] {
      let edges = try zip(chain, chain.dropFirst()).map { try edge("e" + $0, $0, $1, "broader") }
      let rules = Reasoner(nodes: nodes, premises: edges)
      #expect(try rules.validate().valid)
      let result = try rules.relations(from: ref(chain[0]))
      #expect(result.truncated && result.relations.count == 16)
      let related = try edge("mixed", chain[0], chain[17], "related")
      let conflict = try Reasoner(nodes: nodes, premises: edges + [related]).validate()
      #expect(conflict.complete && conflict.issues.first?.kind == .relatedHierarchyConflict)
      let loop = try edge("loop", chain[17], chain[0], "broader")
      let cycle = try Reasoner(nodes: nodes, premises: edges + [loop]).validate()
      #expect(cycle.complete && cycle.issues.first?.assertionIDs.count == 18)
    }
  }

  @Test func fourthProofCanBeTheOnlyValidContinuation() throws {
    let branches = ["b1", "b2", "b3", "b4"]
    let nodes = (branches + ["a", "d", "e"]).map { vertex($0) }
    var edges = [try edge("de", "d", "e", "broader")]
    for b in branches {
      edges += try [edge("a" + b, "a", b, "broader"), edge(b + "d", b, "d", "broader")]
      if b == "b4" { continue }
      let denied = try edge(b + "e", b, "e", "broader")
      edges.append(.init(assertionID: denied.assertionID, revision: revision, subject: denied.subject,
        predicateID: denied.predicateID, object: denied.object, predicateSemanticDigest: denied.predicateSemanticDigest,
        polarity: .negated))
    }
    let rules = Reasoner(nodes: nodes, premises: edges)
    let path = try #require(try rules.paths(from: ref("a"), to: ref("e")).paths.first)
    #expect(path.steps.map(\.assertionID) == ["ab4", "b4d", "de"])
    let result = try rules.relations(from: ref("a"))
    #expect(result.truncated && result.relations.count { $0.object == ref("d") } == 3)
    #expect(result.relations.first { $0.object == ref("e") }?.proof == path.steps)
    let inverse = try rules.neighborhood(from: ref("e")).classification
    #expect(inverse.relations.first { $0.subject == ref("a") }?.proof == path.steps)

    // Mirror the graph so that incoming classification must keep the fourth proof too.
    let reversed = try edges.map { edge in
      RelationPremise(assertionID: edge.assertionID, revision: revision, subject: try #require(edge.object.node),
        predicateID: edge.predicateID, object: .node(edge.subject), predicateSemanticDigest: edge.predicateSemanticDigest,
        polarity: edge.polarity)
    }
    let classification = try Reasoner(nodes: nodes, premises: reversed).neighborhood(from: ref("a")).classification
    let proof = classification.relations.first { $0.subject == ref("e") }?.proof
    #expect(proof?.map(\.assertionID) == ["de", "b4d", "ab4"])
  }

  private func ref(_ id: String, _ kind: RecordReference.Kind = .concept) -> RecordReference {
    .init(kind: kind, recordID: id)
  }
  private func vertex(_ id: String, kind: ConceptKind = .concept) -> OntologyNode {
    .init(concept: id, kind: kind)
  }
  private func assertionVertex(_ id: String) -> OntologyNode {
    .init(assertion: id)
  }
  private func edge(_ id: String, _ subject: String, _ object: String, _ predicate: String,
    eligible: Bool = true) throws -> RelationPremise {
    try edge(id, ref(subject), ref(object), predicate, eligible: eligible)
  }
  private func edge(_ id: String, _ subject: RecordReference, _ object: RecordReference,
    _ predicate: String, eligible: Bool = true) throws -> RelationPremise {
    let predicateID = "urn:folio:predicate:" + predicate
    let definition = try #require(OntologyProfile.personal.predicate(id: predicateID))
    return .init(assertionID: id, revision: revision, subject: subject, predicateID: predicateID, object: .node(object),
      predicateSemanticDigest: try definition.semanticDigest(profileID: OntologyProfile.personalID), polarity: eligible ? .affirmed : .unspecified)
  }
}

import Foundation

/// Bounded, read-only rules over caller-admitted records. No result becomes a source fact.
public struct WikiKnowledgeGraphRules: Sendable {
  public let profile: WikiKnowledgeProfile
  public let vertices: [WikiKnowledgeGraphVertex]
  public let edges: [WikiKnowledgeGraphEdge]

  public init(profile: WikiKnowledgeProfile, vertices: [WikiKnowledgeGraphVertex], edges: [WikiKnowledgeGraphEdge]) {
    self.profile = profile; self.vertices = vertices; self.edges = edges
  }

  public func validate(maximumWork: Int = 2_000) throws -> WikiKnowledgeGraphValidation {
    var budget = try Budget(maximumWork)
    let kernel = try prepare(budget: &budget)
    return .init(issues: kernel.issues, complete: kernel.complete, truncated: !kernel.complete, work: budget.work)
  }

  public func paths(from start: WikiKnowledgeNodeReference, to end: WikiKnowledgeNodeReference,
    predicateIDs: Set<String> = [], maximumDepth: Int = 3, maximumPaths: Int = 3,
    maximumWork: Int = 2_000) throws -> WikiKnowledgeGraphPathResult {
    guard (1...3).contains(maximumPaths) else { throw WikiError.invalidSource("Proof paths must be between 1 and 3.") }
    let result = try traverse(from: start, to: end, predicates: predicateIDs, maximumDepth: maximumDepth,
      maximumPaths: maximumPaths, maximumWork: maximumWork)
    return .init(paths: result.relations.filter { $0.object == end }.map { .init(steps: $0.proof) },
      complete: result.complete, truncated: result.truncated, work: result.work, diagnostics: result.diagnostics)
  }

  public func relations(from start: WikiKnowledgeNodeReference, maximumDepth: Int = 16,
    maximumWork: Int = 2_000) throws -> WikiKnowledgeGraphRelationResult {
    try traverse(from: start, to: nil, predicates: [], maximumDepth: maximumDepth,
      maximumPaths: 3, maximumWork: maximumWork)
  }

  private struct Budget {
    let maximum: Int
    var work = 0
    var exhausted = false
    init(_ maximum: Int) throws {
      guard (1...2_000).contains(maximum) else { throw WikiError.invalidSource("Knowledge rule work must be between 1 and 2,000.") }
      self.maximum = maximum
    }
    mutating func consume() throws -> Bool {
      try Task.checkCancellation()
      guard work < maximum else { exhausted = true; return false }
      work += 1
      return true
    }
  }

  private struct Kernel {
    var vertices: [WikiKnowledgeNodeReference: WikiKnowledgeGraphVertex] = [:]
    var active: [WikiKnowledgeGraphEdge] = []
    var outgoing: [WikiKnowledgeNodeReference: [WikiKnowledgeGraphStep]] = [:]
    var issues: [WikiKnowledgeGraphIssue] = []
    var cyclic = Set<WikiKnowledgeNodeReference>()
    var conflictingAssertions = Set<String>()
    var complete = true
  }

  private func prepare(budget: inout Budget) throws -> Kernel {
    _ = try profile.validated()
    var kernel = Kernel()
    var duplicateNodes = Set<WikiKnowledgeNodeReference>()
    for vertex in vertices {
      guard try budget.consume() else { kernel.complete = false; break }
      do {
        _ = try vertex.reference.validated()
        guard vertex.endpointKind != nil, WikiKnowledgeProvenance.isDigest(vertex.revision) else {
          throw WikiError.invalidSource("A graph node has an invalid kind or revision.")
        }
        if duplicateNodes.contains(vertex.reference) || kernel.vertices.updateValue(vertex, forKey: vertex.reference) != nil {
          duplicateNodes.insert(vertex.reference); kernel.vertices.removeValue(forKey: vertex.reference)
          kernel.issues.append(.init(kind: .duplicateIdentity, message: "Duplicate knowledge node: \(vertex.reference.id)"))
        }
      } catch { kernel.issues.append(.init(kind: .invalidIdentity, message: error.localizedDescription)) }
    }
    var admitted: [String: WikiKnowledgeGraphEdge] = [:]
    var duplicateAssertions = Set<String>()
    if kernel.complete {
      for edge in edges {
        guard try budget.consume() else { kernel.complete = false; break }
        if duplicateAssertions.contains(edge.assertionID) || admitted[edge.assertionID] != nil {
          duplicateAssertions.insert(edge.assertionID); admitted.removeValue(forKey: edge.assertionID)
          kernel.issues.append(.init(kind: .duplicateIdentity, assertionIDs: [edge.assertionID], message: "Duplicate relation assertion identity."))
          continue
        }
        do { try WikiKnowledgeNodeReference.validateIdentity(edge.assertionID) }
        catch {
          kernel.issues.append(.init(kind: .invalidIdentity, assertionIDs: [edge.assertionID], message: error.localizedDescription)); continue
        }
        guard WikiKnowledgeProvenance.isDigest(edge.revision) else {
          kernel.issues.append(.init(kind: .invalidIdentity, assertionIDs: [edge.assertionID], message: "Invalid assertion revision.")); continue
        }
        guard let predicate = profile.predicate(id: edge.predicateID) else {
          kernel.issues.append(.init(kind: .unsupportedPredicate, assertionIDs: [edge.assertionID], message: "Unknown knowledge predicate: \(edge.predicateID)")); continue
        }
        guard try predicate.semanticDigest(profileID: profile.profileID, schemaVersion: profile.schemaVersion) == edge.predicateSemanticDigest else {
          kernel.issues.append(.init(kind: .changedMeaning, assertionIDs: [edge.assertionID], message: "The saved predicate meaning differs from the current definition.")); continue
        }
        guard let subjectKind = kernel.vertices[edge.subject]?.endpointKind else {
          kernel.issues.append(.init(kind: .missingEndpoint, assertionIDs: [edge.assertionID], message: "The relation subject is missing or invalid.")); continue
        }
        let objectKind: WikiKnowledgeEndpointKind
        switch edge.object {
        case .valueField: objectKind = .valueField
        case .node(let reference):
          guard let kind = kernel.vertices[reference]?.endpointKind else {
            kernel.issues.append(.init(kind: .missingEndpoint, assertionIDs: [edge.assertionID], message: "The relation object is missing or invalid.")); continue
          }
          objectKind = kind
        }
        guard predicate.allows(subject: subjectKind, object: objectKind) else {
          kernel.issues.append(.init(kind: .invalidEndpointKind, assertionIDs: [edge.assertionID], message: "The predicate does not permit these endpoint kinds.")); continue
        }
        admitted[edge.assertionID] = edge
      }
    }
    kernel.active = admitted.values.filter(\.eligibleForInference).sorted { $0.assertionID < $1.assertionID }
    for edge in kernel.active {
      guard let object = edge.object.node else { continue }
      let step = WikiKnowledgeGraphStep(assertionID: edge.assertionID, revision: edge.revision,
        subject: edge.subject, predicateID: edge.predicateID, object: object)
      kernel.outgoing[edge.subject, default: []].append(step)
      if profile.predicate(id: edge.predicateID)?.rule == .symmetric {
        kernel.outgoing[object, default: []].append(.init(assertionID: edge.assertionID, revision: edge.revision,
          subject: object, predicateID: edge.predicateID, object: edge.subject, reversed: true))
      }
    }
    for node in kernel.outgoing.keys {
      kernel.outgoing[node]?.sort { $0.assertionID == $1.assertionID ? $0.object.id < $1.object.id : $0.assertionID < $1.assertionID }
    }
    if kernel.complete { try checkHierarchy(kernel: &kernel, budget: &budget) }
    if kernel.complete { try checkRelated(kernel: &kernel, budget: &budget) }
    if !kernel.complete {
      kernel.issues.append(.init(kind: .budgetExceeded, message: "Structural validation is incomplete at its work or depth limit."))
    }
    return kernel
  }

  private func checkHierarchy(kernel: inout Kernel, budget: inout Budget) throws {
    // Separate traversals prevent concept broader edges from becoming class axioms.
    for rule in [WikiKnowledgeRule.broaderReachable, .subclassReachable] {
      var colors: [WikiKnowledgeNodeReference: Int] = [:]
      var stack: [WikiKnowledgeNodeReference] = []
      var proof: [WikiKnowledgeGraphStep] = []
      var reported = Set<String>()
      func visit(_ node: WikiKnowledgeNodeReference) throws {
        guard kernel.complete else { return }
        guard try budget.consume() else { kernel.complete = false; return }
        colors[node] = 1; stack.append(node)
        defer { stack.removeLast(); colors[node] = 2 }
        for step in kernel.outgoing[node] ?? [] where profile.predicate(id: step.predicateID)?.rule == rule {
          guard try budget.consume() else { kernel.complete = false; return }
          if colors[step.object] == 1, let offset = stack.firstIndex(of: step.object) {
            let ids = Array(proof.dropFirst(offset)).map(\.assertionID) + [step.assertionID]
            let key = ids.sorted().joined(separator: "|")
            if reported.insert(key).inserted {
              kernel.issues.append(.init(kind: .hierarchyCycle, assertionIDs: ids, message: "A local hierarchy contains a cycle; its nodes are excluded from inference."))
            }
            kernel.cyclic.formUnion(stack[offset...])
          } else if colors[step.object] == nil {
            guard stack.count <= 16 else { kernel.complete = false; return }
            proof.append(step); try visit(step.object); proof.removeLast()
          }
        }
      }
      let roots = kernel.outgoing.keys.sorted { $0.id < $1.id }
      for root in roots where colors[root] == nil {
        // Non-hierarchy nodes do not spend a hierarchy traversal slot.
        guard (kernel.outgoing[root] ?? []).contains(where: { profile.predicate(id: $0.predicateID)?.rule == rule }) else { continue }
        try visit(root)
        if !kernel.complete { return }
      }
    }
  }

  private func checkRelated(kernel: inout Kernel, budget: inout Budget) throws {
    for edge in kernel.active where profile.predicate(id: edge.predicateID)?.rule == .symmetric {
      guard let target = edge.object.node else { continue }
      var hierarchyProof: [String]?
      for (start, end) in [(edge.subject, target), (target, edge.subject)] {
        var queue: [(WikiKnowledgeNodeReference, [String])] = [(start, [])]
        var cursor = 0
        var seen: Set<WikiKnowledgeNodeReference> = [start]
        while cursor < queue.count, hierarchyProof == nil {
          let (node, proof) = queue[cursor]; cursor += 1
          for step in kernel.outgoing[node] ?? [] where profile.predicate(id: step.predicateID)?.rule == .broaderReachable {
            guard try budget.consume() else { kernel.complete = false; return }
            if step.object == end { hierarchyProof = proof + [step.assertionID]; break }
            if seen.insert(step.object).inserted {
              guard proof.count + 1 <= 16 else { kernel.complete = false; return }
              queue.append((step.object, proof + [step.assertionID]))
            }
          }
        }
        if hierarchyProof != nil { break }
      }
      if let hierarchyProof {
        let involved = [edge.assertionID] + hierarchyProof
        kernel.conflictingAssertions.formUnion(involved)
        kernel.issues.append(.init(kind: .relatedHierarchyConflict, assertionIDs: involved,
          message: "The same concepts have both associative and hierarchical meaning in this local profile."))
      }
    }
  }

  private struct SearchState {
    let node: WikiKnowledgeNodeReference
    let predicateID: String
    let rule: WikiKnowledgeRule
    let steps: [WikiKnowledgeGraphStep]
    let visited: Set<WikiKnowledgeNodeReference>
  }

  private func traverse(from start: WikiKnowledgeNodeReference, to target: WikiKnowledgeNodeReference?,
    predicates: Set<String>, maximumDepth: Int, maximumPaths: Int, maximumWork: Int) throws -> WikiKnowledgeGraphRelationResult {
    guard (1...16).contains(maximumDepth) else { throw WikiError.invalidSource("Rule depth must be between 1 and 16.") }
    var budget = try Budget(maximumWork)
    let kernel = try prepare(budget: &budget)
    guard kernel.vertices[start] != nil, target.map({ kernel.vertices[$0] != nil }) ?? true else {
      throw WikiError.invalidSource("The requested knowledge node is outside the admitted graph.")
    }
    var diagnostics = kernel.issues.map(\.message)
    var complete = kernel.complete && kernel.issues.isEmpty
    var truncated = !kernel.complete
    if !kernel.cyclic.isEmpty { complete = false; diagnostics.append("Hierarchy cycles suppress affected inference paths.") }
    var queue: [SearchState] = []
    var cursor = 0
    var result: [WikiKnowledgeGraphRelation] = []
    var proofs: [String: Int] = [:]

    func permitted(_ step: WikiKnowledgeGraphStep) -> Bool {
      (predicates.isEmpty || predicates.contains(step.predicateID))
        && !kernel.conflictingAssertions.contains(step.assertionID)
    }
    func add(_ state: SearchState) -> Bool {
      guard target == nil || state.node == target else { return true }
      let key = target == nil ? state.predicateID + "|" + state.node.id : "target"
      let count = proofs[key, default: 0]
      guard count < maximumPaths else { complete = false; truncated = true; return false }
      proofs[key] = count + 1
      result.append(.init(subject: start, predicateID: state.predicateID, object: state.node,
        direct: state.steps.count == 1 && !state.steps[0].reversed, proof: state.steps))
      return true
    }
    for step in kernel.outgoing[start] ?? [] where permitted(step) {
      guard try budget.consume() else { complete = false; truncated = true; break }
      let rule = profile.predicate(id: step.predicateID)?.rule ?? .directOnly
      let state = SearchState(node: step.object, predicateID: step.predicateID, rule: rule,
        steps: [step], visited: [start, step.object])
      _ = add(state)
      if kernel.complete, !kernel.cyclic.contains(start), !kernel.cyclic.contains(step.object),
        [.broaderReachable, .subclassReachable, .instanceInheritance].contains(rule), step.object != start {
        queue.append(state)
      }
    }
    while cursor < queue.count {
      try Task.checkCancellation()
      let state = queue[cursor]; cursor += 1
      let nextRule: WikiKnowledgeRule = state.rule == .instanceInheritance ? .subclassReachable : state.rule
      let nextSteps = (kernel.outgoing[state.node] ?? []).filter { step in
        permitted(step) && profile.predicate(id: step.predicateID)?.rule == nextRule
          && !kernel.cyclic.contains(step.object) && !state.visited.contains(step.object)
      }
      if state.steps.count >= maximumDepth {
        if !nextSteps.isEmpty { complete = false; truncated = true }
        continue
      }
      for step in nextSteps {
        guard try budget.consume() else { complete = false; truncated = true; break }
        let next = SearchState(node: step.object, predicateID: state.predicateID, rule: state.rule,
          steps: state.steps + [step], visited: state.visited.union([step.object]))
        if add(next) { queue.append(next) }
      }
      if budget.exhausted { break }
    }
    if truncated { diagnostics.append("The requested relation expansion is partial at its depth, proof or work limit.") }
    return .init(relations: result, complete: complete, truncated: truncated, work: budget.work,
      diagnostics: Array(Set(diagnostics)).sorted())
  }
}

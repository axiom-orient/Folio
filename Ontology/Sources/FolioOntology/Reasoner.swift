import Foundation

/// Bounded, read-only rules over caller-admitted records. No result becomes a source fact.
public struct Reasoner: Sendable {
  public let profile: OntologyProfile
  public let nodes: [OntologyNode]
  public let premises: [RelationPremise]

  public init(profile: OntologyProfile = .personal, nodes: [OntologyNode], premises: [RelationPremise]) {
    self.profile = profile; self.nodes = nodes; self.premises = premises
  }

  public func validate(maximumWork: Int = 2_000) throws -> OntologyValidation {
    var budget = try Budget(maximumWork)
    let kernel = try prepare(budget: &budget)
    return .init(issues: kernel.issues, complete: kernel.complete, truncated: !kernel.complete, work: budget.work)
  }

  public func paths(from start: RecordReference, to end: RecordReference,
    predicateIDs: Set<String> = [], maximumDepth: Int = 3, maximumPaths: Int = 3,
    maximumWork: Int = 2_000) throws -> PathResult {
    guard (1...3).contains(maximumPaths) else { throw OntologyError("Proof paths must be between 1 and 3.") }
    let result = try traverse(from: start, to: end, predicates: predicateIDs, maximumDepth: maximumDepth,
      maximumPaths: maximumPaths, maximumWork: maximumWork)
    return .init(paths: result.relations.filter { $0.object == end }.map { .init(steps: $0.proof) },
      complete: result.complete, truncated: result.truncated, work: result.work, diagnostics: result.diagnostics)
  }

  public func relations(from start: RecordReference, maximumDepth: Int = 16,
    maximumWork: Int = 2_000) throws -> RelationResult {
    try traverse(from: start, to: nil, predicates: [], maximumDepth: maximumDepth,
      maximumPaths: 3, maximumWork: maximumWork)
  }

  /// Both directions use the same admitted premises, structural checks and work budget.
  public func neighborhood(from start: RecordReference, maximumDepth: Int = 16, includeClassification: Bool = true)
    throws -> (validation: OntologyValidation, result: RelationResult,
      classification: RelationResult) {
    guard (1...16).contains(maximumDepth) else { throw OntologyError("Rule depth must be between 1 and 16.") }
    var validationBudget = try Budget(1_000)
    let kernel = try prepare(budget: &validationBudget, includeClassification: includeClassification)
    let validation = OntologyValidation(issues: kernel.issues, complete: kernel.complete,
      truncated: !kernel.complete, work: validationBudget.work)
    var budget = try Budget(2_000 - validation.work)
    let result = try traverse(from: start, to: nil, predicates: [], maximumDepth: maximumDepth,
      maximumPaths: 3, kernel: kernel, budget: &budget)
    let classification = includeClassification
      ? try traverse(from: start, to: nil, predicates: [], maximumDepth: maximumDepth,
        maximumPaths: 3, kernel: kernel, budget: &budget, incoming: true)
      : RelationResult(relations: [], complete: true, truncated: false, work: 0, diagnostics: [])
    return (validation, result, classification)
  }

  private struct Budget {
    let maximum: Int
    var work = 0
    var exhausted = false
    init(_ maximum: Int) throws {
      guard (1...2_000).contains(maximum) else { throw OntologyError("Knowledge rule work must be between 1 and 2,000.") }
      self.maximum = maximum
    }
    mutating func consume() throws -> Bool {
      try Task.checkCancellation()
      guard work < maximum else { exhausted = true; return false }
      work += 1
      return true
    }
  }

  private struct Exclusion: Hashable {
    let subject: RecordReference
    let predicateID: String
    let object: RecordReference
  }

  private struct Kernel {
    var nodes: [RecordReference: OntologyNode] = [:]
    var active: [RelationPremise] = []
    var outgoing: [RecordReference: [ProofStep]] = [:]
    var classification: [RecordReference: [ProofStep]] = [:]
    var excluded = Set<Exclusion>()
    var issues: [OntologyIssue] = []
    var cyclic = Set<RecordReference>()
    var complete = true
  }

  private func prepare(budget: inout Budget, includeClassification: Bool = false) throws -> Kernel {
    _ = try profile.validated()
    var kernel = Kernel()
    var duplicateNodes = Set<RecordReference>()
    for node in nodes {
      guard try budget.consume() else { kernel.complete = false; break }
      do {
        _ = try node.reference.validated()
        if duplicateNodes.contains(node.reference) || kernel.nodes.updateValue(node, forKey: node.reference) != nil {
          duplicateNodes.insert(node.reference); kernel.nodes.removeValue(forKey: node.reference)
          kernel.issues.append(.init(kind: .duplicateIdentity, message: "Duplicate knowledge node: \(node.reference.id)"))
        }
      } catch { kernel.issues.append(.init(kind: .invalidIdentity, message: error.localizedDescription)) }
    }
    var admitted: [String: RelationPremise] = [:]
    var duplicateAssertions = Set<String>()
    if kernel.complete {
      for edge in premises {
        guard try budget.consume() else { kernel.complete = false; break }
        if duplicateAssertions.contains(edge.assertionID) || admitted[edge.assertionID] != nil {
          duplicateAssertions.insert(edge.assertionID); admitted.removeValue(forKey: edge.assertionID)
          kernel.issues.append(.init(kind: .duplicateIdentity, assertionIDs: [edge.assertionID], message: "Duplicate relation assertion identity."))
          continue
        }
        do { try RecordReference.validateIdentity(edge.assertionID) }
        catch {
          kernel.issues.append(.init(kind: .invalidIdentity, assertionIDs: [edge.assertionID], message: error.localizedDescription)); continue
        }
        guard !edge.revision.isEmpty, edge.revision.utf8.count <= 512 else {
          kernel.issues.append(.init(kind: .invalidIdentity, assertionIDs: [edge.assertionID], message: "Invalid assertion revision.")); continue
        }
        guard let predicate = profile.predicate(id: edge.predicateID) else {
          kernel.issues.append(.init(kind: .unsupportedPredicate, assertionIDs: [edge.assertionID], message: "Unknown knowledge predicate: \(edge.predicateID)")); continue
        }
        guard try predicate.semanticDigest(profileID: profile.profileID, schemaVersion: profile.schemaVersion) == edge.predicateSemanticDigest else {
          kernel.issues.append(.init(kind: .changedMeaning, assertionIDs: [edge.assertionID], message: "The saved predicate meaning differs from the current definition.")); continue
        }
        guard let subjectKind = kernel.nodes[edge.subject]?.endpointKind else {
          kernel.issues.append(.init(kind: .missingEndpoint, assertionIDs: [edge.assertionID], message: "The relation subject is missing or invalid.")); continue
        }
        let objectKind: EndpointKind
        switch edge.object {
        case .valueField: objectKind = .valueField
        case .node(let reference):
          guard let kind = kernel.nodes[reference]?.endpointKind else {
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
    for edge in admitted.values where edge.polarity == .negated {
      guard let object = edge.object.node else { continue }
      kernel.excluded.insert(.init(subject: edge.subject, predicateID: edge.predicateID, object: object))
      if profile.predicate(id: edge.predicateID)?.rule == .symmetric {
        kernel.excluded.insert(.init(subject: object, predicateID: edge.predicateID, object: edge.subject))
      }
    }
    for edge in admitted.values.sorted(by: { $0.assertionID < $1.assertionID }) where edge.polarity == .affirmed {
      if let object = edge.object.node,
        kernel.excluded.contains(.init(subject: edge.subject, predicateID: edge.predicateID, object: object)) {
        kernel.issues.append(.init(kind: .contradiction, assertionIDs: [edge.assertionID],
          message: "A directly denied relation was excluded from reasoning."))
        continue
      }
      kernel.active.append(edge)
    }
    for edge in kernel.active {
      guard let object = edge.object.node else { continue }
      let step = ProofStep(assertionID: edge.assertionID, revision: edge.revision,
        subject: edge.subject, predicateID: edge.predicateID, object: object)
      kernel.outgoing[edge.subject, default: []].append(step)
      let rule = profile.predicate(id: edge.predicateID)?.rule ?? .directOnly
      if rule == .symmetric {
        kernel.outgoing[object, default: []].append(.init(assertionID: edge.assertionID, revision: edge.revision,
          subject: object, predicateID: edge.predicateID, object: edge.subject, reversed: true))
      } else if includeClassification && [.broaderReachable, .subclassReachable, .instanceInheritance].contains(rule) {
        kernel.classification[object, default: []].append(step)
      }
    }
    for node in kernel.outgoing.keys {
      kernel.outgoing[node]?.sort { $0.assertionID == $1.assertionID ? $0.object.id < $1.object.id : $0.assertionID < $1.assertionID }
    }
    if kernel.complete { try checkHierarchy(kernel: &kernel, budget: &budget) }
    if kernel.complete { try checkRelated(kernel: &kernel, budget: &budget) }
    if !kernel.complete {
      kernel.issues.append(.init(kind: .budgetExceeded, message: "Structural validation is incomplete at its work limit."))
    }
    return kernel
  }

  private func checkHierarchy(kernel: inout Kernel, budget: inout Budget) throws {
    // Iterative Tarjan: the query's proof depth must not limit validation.
    struct Frame {
      let node: RecordReference
      var low: Int
      var next = 0
    }
    for rule in [InferenceRule.broaderReachable, .subclassReachable] {
      let hierarchy = kernel.outgoing.compactMapValues { steps -> [ProofStep]? in
        let matches = steps.filter { profile.predicate(id: $0.predicateID)?.rule == rule }
        return matches.isEmpty ? nil : matches
      }
      var order: [RecordReference: Int] = [:]
      var stack: [RecordReference] = []
      var pending = Set<RecordReference>()
      var frames: [Frame] = []
      func enter(_ node: RecordReference) {
        let index = order.count
        order[node] = index
        stack.append(node)
        pending.insert(node)
        frames.append(Frame(node: node, low: index))
      }
      for root in hierarchy.keys.sorted(by: { $0.id < $1.id }) where order[root] == nil {
        guard try budget.consume() else { kernel.complete = false; return }
        enter(root)
        while let frame = frames.last {
          let steps = hierarchy[frame.node] ?? []
          if frame.next < steps.count {
            guard try budget.consume() else { kernel.complete = false; return }
            let child = steps[frame.next].object
            let i = frames.count - 1
            frames[i].next += 1
            if let seen = order[child] {
              if pending.contains(child) { frames[i].low = min(frame.low, seen) }
            } else {
              guard try budget.consume() else { kernel.complete = false; return }
              enter(child)
            }
            continue
          }
          frames.removeLast()
          if let parent = frames.last {
            frames[frames.count - 1].low = min(parent.low, frame.low)
          }
          guard frame.low == order[frame.node] else { continue }
          var component = Set<RecordReference>()
          repeat {
            let member = stack.removeLast()
            pending.remove(member)
            component.insert(member)
          } while !component.contains(frame.node)
          guard component.count > 1 || steps.contains(where: { $0.object == frame.node }) else { continue }
          let ids = component.flatMap { hierarchy[$0] ?? [] }.filter { component.contains($0.object) }.map(\.assertionID)
          kernel.cyclic.formUnion(component)
          kernel.issues.append(.init(kind: .hierarchyCycle, assertionIDs: ids.sorted(),
            message: "A local hierarchy contains a cycle; its nodes are excluded from inference."))
        }
      }
    }
  }

  private func checkRelated(kernel: inout Kernel, budget: inout Budget) throws {
    for edge in kernel.active where profile.predicate(id: edge.predicateID)?.rule == .symmetric {
      guard let target = edge.object.node else { continue }
      var involved = Set<String>()
      for (start, end) in [(edge.subject, target), (target, edge.subject)] {
        // Record every predecessor, including alternative proofs of an already
        // reached node. Walk back only from the disputed endpoint.
        var incoming: [RecordReference: [ProofStep]] = [:]
        var queue = [start]
        var seen: Set<RecordReference> = [start]
        var cursor = 0
        while cursor < queue.count {
          let node = queue[cursor]; cursor += 1
          for step in kernel.outgoing[node] ?? [] where profile.predicate(id: step.predicateID)?.rule == .broaderReachable {
            guard try budget.consume() else { kernel.complete = false; return }
            incoming[step.object, default: []].append(step)
            if step.object != end, seen.insert(step.object).inserted {
              queue.append(step.object)
            }
          }
        }
        guard let last = incoming[end]?.first else { continue }
        // Exclude this segment in either traversal, not its individual premises:
        // another branch may legitimately share its prefix or suffix.
        kernel.excluded.insert(.init(subject: start, predicateID: last.predicateID, object: end))
        var pending = [end]
        while let node = pending.popLast() {
          for step in incoming.removeValue(forKey: node) ?? [] {
            guard try budget.consume() else { kernel.complete = false; return }
            involved.insert(step.assertionID)
            if step.subject != start { pending.append(step.subject) }
          }
        }
      }
      if !involved.isEmpty {
        kernel.excluded.insert(.init(subject: edge.subject, predicateID: edge.predicateID, object: target))
        kernel.excluded.insert(.init(subject: target, predicateID: edge.predicateID, object: edge.subject))
        kernel.issues.append(.init(kind: .relatedHierarchyConflict, assertionIDs: [edge.assertionID] + involved.sorted(),
          message: "The same concepts have both associative and hierarchical meaning in this local profile."))
      }
    }
  }

  private struct SearchState {
    let node: RecordReference
    let predicateID: String
    let rule: InferenceRule
    let steps: [ProofStep]
    let visited: Set<RecordReference>
  }

  private func traverse(from start: RecordReference, to target: RecordReference?,
    predicates: Set<String>, maximumDepth: Int, maximumPaths: Int, maximumWork: Int) throws -> RelationResult {
    guard (1...16).contains(maximumDepth) else { throw OntologyError("Rule depth must be between 1 and 16.") }
    var budget = try Budget(maximumWork)
    let kernel = try prepare(budget: &budget)
    return try traverse(from: start, to: target, predicates: predicates, maximumDepth: maximumDepth,
      maximumPaths: maximumPaths, kernel: kernel, budget: &budget)
  }

  private func traverse(from start: RecordReference, to target: RecordReference?,
    predicates: Set<String>, maximumDepth: Int, maximumPaths: Int, kernel: Kernel, budget: inout Budget,
    incoming: Bool = false) throws -> RelationResult {
    guard kernel.complete else {
      return .init(relations: [], complete: false, truncated: true, work: incoming ? 0 : budget.work,
        diagnostics: kernel.issues.map(\.message))
    }
    guard kernel.nodes[start] != nil, target.map({ kernel.nodes[$0] != nil }) ?? true else {
      throw OntologyError("The requested knowledge node is outside the admitted graph.")
    }
    let priorWork = incoming ? budget.work : 0
    let adjacency = incoming ? kernel.classification : kernel.outgoing
    var diagnostics = kernel.issues.map(\.message)
    var complete = kernel.issues.isEmpty
    var truncated = false
    if !kernel.cyclic.isEmpty { complete = false; diagnostics.append("Hierarchy cycles suppress affected inference paths.") }
    var queue: [SearchState] = []
    var cursor = 0
    var result: [Conclusion] = []
    var proofs: [String: Int] = [:]

    func endpoint(_ step: ProofStep) -> RecordReference {
      incoming ? step.subject : step.object
    }
    func permitted(_ step: ProofStep) -> Bool {
      (predicates.isEmpty || predicates.contains(step.predicateID))
        && (!incoming || (!kernel.cyclic.contains(step.subject) && !kernel.cyclic.contains(step.object)))
    }
    func add(_ state: SearchState) -> Bool {
      // Only segments touching the new step can introduce an excluded conclusion.
      // The first premise determines whether the segment is instanceOf or subclassOf.
      if !kernel.excluded.isEmpty, let first = state.steps.first, let last = state.steps.last,
        state.steps.contains(where: { step in
          let from = incoming ? first : step
          return kernel.excluded.contains(.init(subject: from.subject, predicateID: from.predicateID,
            object: incoming ? step.object : last.object))
        }) {
        complete = false
        diagnostics.append("부정되거나 서로 충돌하는 관계가 있어 해당 추론 경로를 제외했습니다.")
        return false
      }
      guard target == nil || state.node == target else { return true }
      let key = target == nil ? state.predicateID + "|" + state.node.id : "target"
      let count = proofs[key, default: 0]
      // A hidden proof can be the only one whose continuation is not denied.
      guard count < maximumPaths else {
        complete = false; truncated = true
        return target == nil && !kernel.excluded.isEmpty
      }
      proofs[key] = count + 1
      result.append(.init(subject: incoming ? state.node : start, predicateID: state.predicateID, object: incoming ? start : state.node,
        direct: state.steps.count == 1 && !state.steps[0].reversed, proof: state.steps))
      return true
    }
    for step in adjacency[start] ?? [] where permitted(step) {
      guard try budget.consume() else { complete = false; truncated = true; break }
      let rule = profile.predicate(id: step.predicateID)?.rule ?? .directOnly
      let next = endpoint(step)
      let state = SearchState(node: next, predicateID: step.predicateID, rule: rule,
        steps: [step], visited: [start, next])
      guard add(state) else { continue }
      if !kernel.cyclic.contains(start), !kernel.cyclic.contains(next),
        [.broaderReachable, .subclassReachable, .instanceInheritance].contains(rule), next != start {
        queue.append(state)
      }
    }
    while cursor < queue.count {
      try Task.checkCancellation()
      let state = queue[cursor]; cursor += 1
      let nextRule: InferenceRule = state.rule == .instanceInheritance ? .subclassReachable : state.rule
      let nextSteps = (adjacency[state.node] ?? []).filter { step in
        let rule = profile.predicate(id: step.predicateID)?.rule
        // A class admits both subclasses and instances. Instances have no children.
        let inherits = incoming && nextRule == .subclassReachable && rule == .instanceInheritance
        return permitted(step) && (rule == nextRule || inherits)
          && !kernel.cyclic.contains(endpoint(step)) && !state.visited.contains(endpoint(step))
      }
      if state.steps.count >= maximumDepth {
        if !nextSteps.isEmpty { complete = false; truncated = true }
        continue
      }
      for step in nextSteps {
        guard try budget.consume() else { complete = false; truncated = true; break }
        let next = SearchState(node: endpoint(step), predicateID: incoming ? step.predicateID : state.predicateID,
          rule: state.rule, steps: incoming ? [step] + state.steps : state.steps + [step],
          visited: state.visited.union([endpoint(step)]))
        if add(next) { queue.append(next) }
      }
      if budget.exhausted { break }
    }
    if truncated { diagnostics.append("The requested relation expansion is partial at its depth, proof or work limit.") }
    return .init(relations: result, complete: complete, truncated: truncated, work: budget.work - priorWork,
      diagnostics: Array(Set(diagnostics)).sorted())
  }
}

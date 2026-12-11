import Foundation
import FolioKnowledge

public struct WikiKnowledgeGraphScope: Codable, Hashable, Sendable {
  public let documentID: String?
  public let includePersonal: Bool
  public init(documentID: String? = nil, includePersonal: Bool = true) {
    self.documentID = documentID; self.includePersonal = includePersonal
  }
}

/// Admitted record metadata, not a publication of the stored quotations.
/// Open quotations through the strict evidence readers. Their currentness is
/// deliberately independent of the existence of a Concept or Assertion.
public struct WikiKnowledgeGraphInventory: Sendable {
  public let concepts: [WikiKnowledgeConceptRecord]
  public let assertions: [WikiKnowledgeAssertionRecord]
  public let predicates: [WikiKnowledgePredicateDefinition]
  public let fingerprint: String
  public let diagnostics: [String]
  public let complete: Bool
  public let schemaRevision: String?
  public let profileIdentity: String?
  public let schemaReadable: Bool
  public let recordCurrentness: [String: WikiKnowledgeRecordCurrentness]
  public let bindingCurrentness: [String: Bool]
  public let unresolvedRevisionIDs: Set<String>
  public let scope: WikiKnowledgeGraphScope
  public let checkedAt: Date
  public let atomicSnapshot = false
}

struct WikiKnowledgeGraphRead {
  var inventory: WikiKnowledgeGraphInventory
  let rawRecords: [String: WikiKnowledgeRawRecord]
  let profile: WikiKnowledgeProfile?
  let schemaReadable: Bool
  let snapshotRevision: String
  let resumeAfterDocumentID: String?
  let hasMore: Bool
  var strictRecordIDs = Set<String>()
}

public enum WikiKnowledgeGraphNodeRecord: Sendable {
  case concept(WikiKnowledgeConceptRecord)
  case assertion(WikiKnowledgeAssertionRecord)
}

public struct WikiKnowledgeGraphNode: Sendable, Identifiable {
  public let reference: WikiKnowledgeNodeReference
  public let title: String
  public let nodeKind: WikiKnowledgeNodeKind?
  public let state: String
  public let revision: String
  public let provenance: WikiKnowledgeProvenance?
  public let evidenceCurrentness: WikiKnowledgeRecordCurrentness
  public let record: WikiKnowledgeGraphNodeRecord
  public var id: String { reference.id }
}

public struct WikiKnowledgeGraphNodePage: Sendable {
  public let nodes: [WikiKnowledgeGraphNode]
  public let nextCursor: String?
  public let fingerprint: String
  public let diagnostics: [String]
  public let complete: Bool
  public let scope: WikiKnowledgeGraphScope
  public let atomicSnapshot = false
}

public struct WikiKnowledgeGraphNeighborhood: Sendable {
  public let node: WikiKnowledgeNodeReference
  public let inventory: WikiKnowledgeGraphInventory
  public let result: WikiKnowledgeGraphRelationResult
  public let validation: WikiKnowledgeGraphValidation
  public let maximumDepth: Int
  public let maximumWork = 2_000
  public var complete: Bool { inventory.complete && result.complete && validation.complete }
  public let atomicSnapshot = false
}

public struct WikiKnowledgeGraphPaths: Sendable {
  public let from: WikiKnowledgeNodeReference
  public let to: WikiKnowledgeNodeReference
  public let inventory: WikiKnowledgeGraphInventory
  public let result: WikiKnowledgeGraphPathResult
  public let validation: WikiKnowledgeGraphValidation
  public let maximumDepth: Int
  public let maximumWork = 2_000
  public let maximumPaths = 3
  public var complete: Bool { inventory.complete && result.complete && validation.complete }
  public let atomicSnapshot = false
}

public struct WikiKnowledgeGraphValidationReport: Sendable {
  public let inventory: WikiKnowledgeGraphInventory
  public let validation: WikiKnowledgeGraphValidation
  public var complete: Bool { inventory.complete && validation.complete }
  public let atomicSnapshot = false
}

extension WikiWorkspace {
  public func knowledgeGraphInventory(documentID: String? = nil,
    includePersonal: Bool = true
  ) async throws -> WikiKnowledgeGraphInventory {
    let read = try await knowledgeGraphRead(scope: .init(documentID: documentID, includePersonal: includePersonal))
    if documentID == nil && includePersonal && read.schemaReadable {
      try await updateGraphProjection(read)
      try await validateGraphRead(read)
    }
    return read.inventory
  }

  public func knowledgeGraphNodes(query: String? = nil, nodeKinds: Set<WikiKnowledgeNodeKind> = [],
    recordKinds: Set<WikiKnowledgeNodeReference.Kind> = [], documentID: String? = nil,
    includePersonal: Bool = true, cursor: String? = nil, limit: Int = 50
  ) async throws -> WikiKnowledgeGraphNodePage {
    guard (1...100).contains(limit), query.map({ $0.utf8.count <= 8_192 && !$0.contains("\0") }) ?? true else {
      throw WikiError.invalidSource("지식 목록의 검색어와 한도를 확인해 주세요.")
    }
    let scope = WikiKnowledgeGraphScope(documentID: documentID, includePersonal: includePersonal)
    let parsed = try cursor.map { value -> GraphCursor in
      guard value.utf8.count <= 16_384, let bytes = Data(base64Encoded: value) else {
        throw WikiError.invalidSource("지식 목록 페이지를 다시 열어 주세요.")
      }
      guard let decoded = try? JSONDecoder().decode(GraphCursor.self, from: bytes) else {
        throw WikiError.invalidSource("지식 목록 페이지를 다시 열어 주세요.")
      }
      guard decoded.scope == scope, decoded.query == query, Set(decoded.nodeKinds) == nodeKinds,
        Set(decoded.recordKinds) == recordKinds,
        decoded.sourceScope == knowledgeScopeID else { throw WikiError.changedSource }
      return decoded
    }
    let read = try await knowledgeGraphRead(scope: scope, afterDocumentID: parsed?.afterDocumentID,
      recordLimit: limit, query: query, nodeKinds: nodeKinds, recordKinds: recordKinds)
    if let parsed, parsed.snapshotRevision != read.snapshotRevision || parsed.schemaRevision != read.inventory.schemaRevision {
      throw WikiError.changedSource
    }
    let nodes = Self.graphNodes(read.inventory)
    let nextCursor: String?
    if read.hasMore, let after = read.resumeAfterDocumentID {
      let value = GraphCursor(scope: scope, query: query, nodeKinds: nodeKinds.sorted { $0.rawValue < $1.rawValue },
        recordKinds: recordKinds.sorted { $0.rawValue < $1.rawValue },
        sourceScope: knowledgeScopeID, snapshotRevision: read.snapshotRevision,
        schemaRevision: read.inventory.schemaRevision, afterDocumentID: after)
      nextCursor = try JSONEncoder().encode(value).base64EncodedString()
    } else { nextCursor = nil }
    return .init(nodes: nodes, nextCursor: nextCursor, fingerprint: read.inventory.fingerprint,
      diagnostics: read.inventory.diagnostics, complete: read.inventory.complete, scope: scope)
  }

  public func knowledgeGraphNode(_ reference: WikiKnowledgeNodeReference,
    documentID: String? = nil, includePersonal: Bool = true
  ) async throws -> WikiKnowledgeGraphNode {
    _ = try reference.validated()
    let read = try await knowledgeGraphRead(scope: .init(documentID: documentID, includePersonal: includePersonal),
      exactReference: reference)
    guard let node = Self.graphNodes(read.inventory).first(where: { $0.reference == reference }) else {
      throw WikiError.unavailable("선택한 범위에서 지식 기록을 읽을 수 없습니다.")
    }
    return node
  }

  public func knowledgeGraphNeighborhood(node: WikiKnowledgeNodeReference, depth: Int = 1,
    documentID: String? = nil, includePersonal: Bool = true
  ) async throws -> WikiKnowledgeGraphNeighborhood {
    _ = try node.validated()
    guard (1...2).contains(depth) else { throw WikiError.invalidSource("이웃 조회 깊이는 1 또는 2여야 합니다.") }
    var read = try await knowledgeGraphRead(scope: .init(documentID: documentID, includePersonal: includePersonal), requiredReferences: [node])
    let rules = try graphRules(read: &read, startingAt: node, maximumDepth: depth)
    guard rules.vertices.contains(where: { $0.reference == node }) else {
      throw WikiError.unavailable("선택한 범위에 지식 기록이 없습니다.")
    }
    let validation = try rules.validate(maximumWork: 1_000)
    let result = try rules.relations(from: node, maximumDepth: depth, maximumWork: max(1, 2_000 - validation.work))
    try await validateGraphRead(read)
    return .init(node: node, inventory: read.inventory, result: result, validation: validation, maximumDepth: depth)
  }

  /// The fixed hierarchy rules may follow at most 16 links. This does not
  /// increase the bounded two-hop neighborhood or generalize other predicates.
  public func knowledgeGraphRelations(node: WikiKnowledgeNodeReference, maximumDepth: Int = 16,
    documentID: String? = nil, includePersonal: Bool = true
  ) async throws -> WikiKnowledgeGraphNeighborhood {
    _ = try node.validated()
    guard (1...16).contains(maximumDepth) else { throw WikiError.invalidSource("계층 조회 깊이는 1...16이어야 합니다.") }
    var read = try await knowledgeGraphRead(scope: .init(documentID: documentID, includePersonal: includePersonal), requiredReferences: [node])
    let rules = try graphRules(read: &read, startingAt: node, maximumDepth: maximumDepth)
    guard rules.vertices.contains(where: { $0.reference == node }) else {
      throw WikiError.unavailable("선택한 범위에 지식 기록이 없습니다.")
    }
    let validation = try rules.validate(maximumWork: 1_000)
    let result = try rules.relations(from: node, maximumDepth: maximumDepth, maximumWork: max(1, 2_000 - validation.work))
    try await validateGraphRead(read)
    return .init(node: node, inventory: read.inventory, result: result, validation: validation, maximumDepth: maximumDepth)
  }

  public func knowledgeGraphPaths(from: WikiKnowledgeNodeReference, to: WikiKnowledgeNodeReference,
    maxDepth: Int = 2, predicateIDs: Set<String> = [], documentID: String? = nil,
    includePersonal: Bool = true
  ) async throws -> WikiKnowledgeGraphPaths {
    _ = try from.validated(); _ = try to.validated()
    guard (1...3).contains(maxDepth) else { throw WikiError.invalidSource("관계 경로 깊이는 1...3이어야 합니다.") }
    var read = try await knowledgeGraphRead(scope: .init(documentID: documentID, includePersonal: includePersonal), requiredReferences: [from, to])
    if let profile = read.profile,
      !predicateIDs.allSatisfy({ profile.predicate(id: $0) != nil }) {
      throw WikiError.invalidSource("선택한 관계 정의가 없습니다.")
    }
    let rules = try graphRules(read: &read, startingAt: from, maximumDepth: maxDepth, retainedNodes: [to])
    guard [from, to].allSatisfy({ reference in rules.vertices.contains { $0.reference == reference } }) else {
      throw WikiError.unavailable("선택한 범위에 경로의 두 기록이 모두 있어야 합니다.")
    }
    let validation = try rules.validate(maximumWork: 1_000)
    let result = try rules.paths(from: from, to: to, predicateIDs: predicateIDs,
      maximumDepth: maxDepth, maximumPaths: 3, maximumWork: max(1, 2_000 - validation.work))
    try await validateGraphRead(read)
    return .init(from: from, to: to, inventory: read.inventory, result: result, validation: validation, maximumDepth: maxDepth)
  }

  public func validateKnowledgeGraph(documentID: String? = nil,
    includePersonal: Bool = true
  ) async throws -> WikiKnowledgeGraphValidationReport {
    var read = try await knowledgeGraphRead(scope: .init(documentID: documentID, includePersonal: includePersonal))
    let rules = try graphRules(read: &read, startingAt: nil, maximumDepth: 16)
    let validation = try rules.validate(maximumWork: 2_000)
    try await validateGraphRead(read)
    return .init(inventory: read.inventory, validation: validation)
  }

  func knowledgeGraphRead(scope: WikiKnowledgeGraphScope, afterDocumentID: String? = nil,
    recordLimit: Int? = nil, query: String? = nil, nodeKinds: Set<WikiKnowledgeNodeKind> = [],
    recordKinds: Set<WikiKnowledgeNodeReference.Kind> = [], exactReference: WikiKnowledgeNodeReference? = nil,
    requiredReferences: Set<WikiKnowledgeNodeReference> = [], maximumScan: Int = 2_000
  ) async throws -> WikiKnowledgeGraphRead {
    guard (1...32_768).contains(maximumScan) else { throw WikiError.invalidSource("지식 메타데이터 확인 한도를 확인해 주세요.") }
    try Self.validateGraphIdentity(scope.documentID)
    let snapshot = try await refresh()
    try requireKnowledgeAccess()
    if let id = scope.documentID, !snapshot.documents.contains(where: { $0.id == id }) {
      throw WikiError.invalidSource("선택한 자료가 현재 자료함에 없습니다.")
    }
    var diagnostics = snapshot.diagnostics.map { "\($0.path): \($0.reason)" }
    var profile: WikiKnowledgeProfile?
    var schemaRevision: String?
    var schemaReadable = true
    do { (profile, schemaRevision) = try knowledgeGraphSchema() }
    catch is CancellationError { throw CancellationError() }
    catch {
      schemaReadable = false
      schemaRevision = try? SourceDigest.sha256(knowledgeRead(path: "_ontology.md", maximumBytes: 65_536))
      diagnostics.append("지식 관계 정의를 읽을 수 없습니다: \(error.localizedDescription)")
    }
    let candidates = requiredReferences.isEmpty ? nil
      : try Self.graphCandidates(in: snapshot, seeds: requiredReferences, maximumRecords: maximumScan)
    if let candidates { diagnostics.append(contentsOf: candidates.diagnostics) }
    var concepts: [WikiKnowledgeConceptRecord] = []
    var assertions: [WikiKnowledgeAssertionRecord] = []
    var rawRecords: [String: WikiKnowledgeRawRecord] = [:]
    var currentness: [String: WikiKnowledgeRecordCurrentness] = [:]
    var bindings: [String: Bool] = [:]
    var work = 0
    var recordBytes = 0
    var truncated = candidates?.truncated ?? false
    var resumeAfterDocumentID: String?
    var hasMore = false
    let requiredIDs = Set(requiredReferences.map(\.recordID))
    let documents = snapshot.documents.filter { document in
      (afterDocumentID.map { document.id > $0 } ?? true)
        && (exactReference.map { document.id == $0.recordID } ?? true)
        && (candidates.map { $0.recordIDs.contains(document.id) } ?? true)
    }.sorted {
      if requiredIDs.contains($0.id) != requiredIDs.contains($1.id) { return requiredIDs.contains($0.id) }
      return $0.id < $1.id
    }
    documentScan: for document in documents {
      try Task.checkCancellation()
      if work == maximumScan { truncated = true; hasMore = true; break }
      if let recordLimit, concepts.count + assertions.count == recordLimit { hasMore = true; break }
      work += 1
      resumeAfterDocumentID = document.id
      do {
        guard let raw = try knowledgeRecord(document) else { continue }
        guard raw.bytes.count <= 256 * 1024 * 1024 - recordBytes else {
          truncated = true; hasMore = true
          diagnostics.append("지식 메타데이터 256 MiB 한도에 도달했습니다. 결과는 일부 범위입니다.")
          break documentScan
        }
        recordBytes += raw.bytes.count
        let evidence = raw.payload.evidence
        // A selected document is a strict source scope. Personal records without
        // a source never turn it into an implicit whole-library query.
        if let id = scope.documentID,
          evidence.isEmpty || !evidence.allSatisfy({ $0.source.documentID == id }) { continue }
        switch raw.payload {
        case .concept(let concept):
          if !recordKinds.isEmpty && !recordKinds.contains(.concept) { continue }
          if let exactReference, exactReference.kind != .concept { continue }
          if !scope.includePersonal && (concept.provenance?.isPersonal == true || evidence.isEmpty) { continue }
          if !nodeKinds.isEmpty && !nodeKinds.contains(concept.effectiveNodeKind) { continue }
          if let query, !Self.graphMatches(query, in: concept.labels.flatMap { [$0.preferred] + $0.aliases } + [concept.domain]) { continue }
          concepts.append(.init(concept: concept, relativePath: raw.relativePath, revision: raw.revision, record: raw.record))
        case .assertion(let assertion):
          if !recordKinds.isEmpty && !recordKinds.contains(.assertion) { continue }
          if let exactReference, exactReference.kind != .assertion { continue }
          if !scope.includePersonal && (assertion.provenance?.isPersonal == true || evidence.isEmpty) { continue }
          if !nodeKinds.isEmpty { continue }
          if let query, !Self.graphMatches(query, in: [assertion.title]) { continue }
          assertions.append(.init(assertion: assertion, relativePath: raw.relativePath, revision: raw.revision, record: raw.record))
        case .ocrMigration: continue
        }
        rawRecords[raw.payload.id] = raw
        do {
          let current = try knowledgeGraphBindingIsCurrent(raw, validateEvidence: false)
          bindings[raw.payload.id] = current
          currentness[raw.payload.id] = current ? (evidence.isEmpty ? .notApplicable : .unknown) : .changed
          if !current { diagnostics.append("\(raw.relativePath): 연결한 기록이나 관계 정의가 바뀌었습니다.") }
        } catch is CancellationError { throw CancellationError() }
        catch {
          bindings[raw.payload.id] = false
          currentness[raw.payload.id] = (error as? WikiError) == .changedSource ? .changed : .inaccessible
          diagnostics.append("\(raw.relativePath): \(error.localizedDescription)")
        }
      } catch is CancellationError { throw CancellationError() }
      catch { diagnostics.append("\(document.relativePath): \(error.localizedDescription)") }
    }
    var branches: [WikiKnowledgeNodeReference: [String]] = [:]
    for record in assertions where record.assertion.state != .retired {
      if let previous = record.assertion.revises { branches[previous, default: []].append(record.assertion.id) }
    }
    var unresolvedRevisionIDs = Set<String>()
    for (previous, successors) in branches.sorted(by: { $0.key.id < $1.key.id }) where successors.count > 1 {
      unresolvedRevisionIDs.insert(previous.recordID); unresolvedRevisionIDs.formUnion(successors)
      diagnostics.append("\(previous.recordID): 변경안이 둘 이상입니다. 자동으로 하나를 선택하거나 이전 기록을 폐기하지 않습니다.")
    }
    if truncated && work == maximumScan { diagnostics.append("지식 목록에서 최대 \(maximumScan)개 자료를 확인했습니다. 결과는 일부 범위입니다.") }
    // Each raw reader checks its own revision. Recheck the admitted record set
    // after awaits and source access checks; this is still not a multi-file CAS.
    for raw in rawRecords.values {
      try Task.checkCancellation()
      guard SourceDigest.sha256(try knowledgeRead(path: raw.relativePath, maximumBytes: 256 * 1024)) == raw.revision else {
        throw WikiError.changedSource
      }
    }
    let end = try await refresh()
    guard end.revision == snapshot.revision else { throw WikiError.changedSource }
    try requireKnowledgeAccess()
    diagnostics.sort()
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    let manifest = try encoder.encode(GraphManifest(scope: scope, sourceScope: knowledgeScopeID,
      snapshotRevision: snapshot.revision, schemaRevision: schemaRevision,
      records: rawRecords.keys.sorted().compactMap { id in rawRecords[id].map { [id, $0.revision] } }, diagnostics: diagnostics))
    let inventory = WikiKnowledgeGraphInventory(concepts: concepts, assertions: assertions,
      predicates: profile?.predicates ?? [], fingerprint: SourceDigest.sha256(manifest),
      diagnostics: diagnostics, complete: snapshot.coverageComplete && diagnostics.isEmpty && !truncated,
      schemaRevision: schemaRevision, profileIdentity: profile?.profileID, schemaReadable: schemaReadable,
      recordCurrentness: currentness, bindingCurrentness: bindings,
      unresolvedRevisionIDs: unresolvedRevisionIDs,
      scope: scope, checkedAt: Date())
    return .init(inventory: inventory, rawRecords: rawRecords, profile: profile, schemaReadable: schemaReadable, snapshotRevision: snapshot.revision,
      resumeAfterDocumentID: resumeAfterDocumentID, hasMore: hasMore)
  }

  private struct GraphCandidates {
    let recordIDs: Set<String>
    let diagnostics: [String]
    let truncated: Bool
  }

  /// Discover the selected component from revision-bound parser hints. Every
  /// selected record is still decoded and checked against its canonical bytes.
  /// This does not publish a complete-library manifest or trust cached evidence.
  private static func graphCandidates(in snapshot: WikiSnapshot,
    seeds: Set<WikiKnowledgeNodeReference>, maximumRecords: Int
  ) throws -> GraphCandidates {
    let documents = snapshot.documents.sorted { $0.id < $1.id }
    let available = Set(documents.map(\.id))
    var indexes: [String: WikiKnowledgeRecordIndex] = [:]
    var incident: [WikiKnowledgeNodeReference: [String]] = [:]
    var thoughts: [String: [String]] = [:]
    var successors: [WikiKnowledgeNodeReference: [String]] = [:]
    var malformed = 0
    for document in documents {
      try Task.checkCancellation()
      guard let index = document.knowledgeRecordIndex else { continue }
      guard !index.malformed else { malformed += 1; continue }
      indexes[document.id] = index
      if index.role == "assertion" {
        if case .binary(let subject, _, let object)? = index.form {
          incident[subject, default: []].append(document.id)
          if let target = object.node, target != subject { incident[target, default: []].append(document.id) }
        } else {
          for id in Set(index.conceptIDs).sorted() { thoughts[id, default: []].append(document.id) }
        }
        if let previous = index.revises { successors[previous, default: []].append(document.id) }
      }
    }
    var selected = Set<String>()
    var queued = seeds
    var pending = seeds.sorted { $0.id < $1.id }
    var offset = 0
    var truncated = false
    func retain(_ reference: WikiKnowledgeNodeReference) -> Bool {
      guard available.contains(reference.recordID) else { return false }
      if !selected.contains(reference.recordID) {
        guard selected.count < maximumRecords else { truncated = true; return false }
        selected.insert(reference.recordID)
      }
      return true
    }
    func include(_ reference: WikiKnowledgeNodeReference) {
      guard retain(reference) else { return }
      if queued.insert(reference).inserted { pending.append(reference) }
    }
    // Seeds are already queued; include them before expanding any relations.
    for seed in pending { include(seed) }
    // An assertion's own endpoints identify the selected record without
    // expanding its neighborhood through records that do not refer to it.
    for seed in pending where seed.kind == .assertion && selected.contains(seed.recordID) {
      if case .binary(let subject, _, let object)? = indexes[seed.recordID]?.form {
        _ = retain(subject)
        if let target = object.node { _ = retain(target) }
      }
    }
    while offset < pending.count {
      try Task.checkCancellation()
      let reference = pending[offset]; offset += 1
      for id in incident[reference] ?? [] {
        include(.init(kind: .assertion, recordID: id))
        guard selected.contains(id), let index = indexes[id],
          case .binary(let subject, _, let object)? = index.form else { continue }
        include(subject)
        if let target = object.node { include(target) }
      }
      if reference.kind == .concept {
        for id in thoughts[reference.recordID] ?? [] { include(.init(kind: .assertion, recordID: id)) }
      }
      if let previous = indexes[reference.recordID]?.revises { include(previous) }
      for id in successors[reference] ?? [] { include(.init(kind: .assertion, recordID: id)) }
    }
    var diagnostics: [String] = []
    if malformed > 0 { diagnostics.append("\(malformed)개 지식 메타데이터를 해석하지 못했습니다. 관계 조회는 일부 범위입니다.") }
    if truncated { diagnostics.append("선택한 대상의 연결 기록 \(maximumRecords)개 한도에 도달했습니다. 관계 조회는 일부 범위입니다.") }
    return .init(recordIDs: selected, diagnostics: diagnostics, truncated: truncated)
  }

  func graphRules(read: inout WikiKnowledgeGraphRead, startingAt node: WikiKnowledgeNodeReference?,
    maximumDepth: Int, retainedNodes: Set<WikiKnowledgeNodeReference> = []
  ) throws -> WikiKnowledgeGraphRules {
    guard read.schemaReadable else { throw WikiError.unavailable("지식 관계 정의를 읽을 수 없습니다.") }
    // Reading a personal node or its text claims does not create a profile.
    // Existing binary claims still require their stored schema/endpoint binding.
    let profile = read.profile ?? .personal
    let inventory = read.inventory
    let vertices = inventory.concepts.map { WikiKnowledgeGraphVertex(
      reference: .init(kind: .concept, recordID: $0.concept.id), nodeKind: $0.concept.effectiveNodeKind, revision: $0.revision)
    } + inventory.assertions.map { WikiKnowledgeGraphVertex(
      reference: .init(kind: .assertion, recordID: $0.assertion.id), nodeKind: nil, revision: $0.revision)
    }
    var allowedIDs = Set<String>()
    var expansionTruncated = false
    if let node {
      var frontier: Set<WikiKnowledgeNodeReference> = [node]
      var visited = frontier
      var work = 0
      for _ in 0..<maximumDepth {
        var next = Set<WikiKnowledgeNodeReference>()
        for record in inventory.assertions {
          try Task.checkCancellation()
          guard case .binary(let subject, _, let object)? = record.assertion.form,
            frontier.contains(subject) || object.node.map(frontier.contains) == true else { continue }
          work += 1
          if work > 2_000 { expansionTruncated = true; break }
          allowedIDs.insert(record.assertion.id)
          if visited.insert(subject).inserted { next.insert(subject) }
          if let object = object.node, visited.insert(object).inserted { next.insert(object) }
        }
        if next.isEmpty || work > 2_000 { break }
        frontier = next
      }
    } else { allowedIDs = Set(inventory.assertions.map { $0.assertion.id }) }
    var currentness = inventory.recordCurrentness
    var diagnostics = inventory.diagnostics
    var checkedEndpoints: [String: Bool] = [:]
    if expansionTruncated { diagnostics.append("관계 후보 전개 2,000회 한도에 도달했습니다. 계산 결과는 일부 범위입니다.") }
    var edges: [WikiKnowledgeGraphEdge] = []
    for record in inventory.assertions {
      try Task.checkCancellation()
      let assertion = record.assertion
      guard case .binary(let subject, let predicateID, let object)? = assertion.form else { continue }
      if node != nil && !allowedIDs.contains(assertion.id) { continue }
      let meaning = record.record.fields["graphBinding"]?.objectValue?["predicateSemanticDigest"]?.stringValue ?? ""
      let unqualified = assertion.conditions.isEmpty && assertion.edition == nil && assertion.value == nil && assertion.unit == nil
      var eligible = allowedIDs.contains(assertion.id) && assertion.state == .accepted
        && assertion.polarity == .affirmed && unqualified && inventory.bindingCurrentness[assertion.id] == true
        && !inventory.unresolvedRevisionIDs.contains(assertion.id)
      if eligible, let raw = read.rawRecords[assertion.id] {
        do {
          eligible = try knowledgeGraphBindingIsCurrent(raw, validateEvidence: true)
          if eligible { read.strictRecordIDs.insert(assertion.id) }
          currentness[assertion.id] = eligible ? (assertion.allEvidence.isEmpty ? .notApplicable : .current) : .changed
        } catch is CancellationError { throw CancellationError() }
        catch {
          eligible = false; currentness[assertion.id] = (error as? WikiError) == .changedSource ? .changed : .inaccessible
          diagnostics.append("\(record.relativePath): 원문·연결을 확인하지 못해 계산 전제에서 제외했습니다.")
        }
      }
      let endpoints = [subject] + [object.node].compactMap { $0 }
      for endpoint in endpoints {
        eligible = eligible && !inventory.unresolvedRevisionIDs.contains(endpoint.recordID)
        switch endpoint.kind {
        case .concept:
          eligible = eligible && inventory.concepts.contains { $0.concept.id == endpoint.recordID && $0.concept.state == .accepted }
        case .assertion:
          eligible = eligible && inventory.assertions.contains { $0.assertion.id == endpoint.recordID && $0.assertion.state == .accepted }
        }
        if eligible {
          if let checked = checkedEndpoints[endpoint.id] { eligible = checked }
          else if let endpointRaw = read.rawRecords[endpoint.recordID] {
            do {
              let current = try knowledgeGraphBindingIsCurrent(endpointRaw, validateEvidence: true)
              if current { read.strictRecordIDs.insert(endpoint.recordID) }
              checkedEndpoints[endpoint.id] = current; eligible = current
              currentness[endpoint.recordID] = current ? (endpointRaw.payload.evidence.isEmpty ? .notApplicable : .current) : .changed
            } catch is CancellationError { throw CancellationError() }
            catch {
              eligible = false; checkedEndpoints[endpoint.id] = false
              currentness[endpoint.recordID] = (error as? WikiError) == .changedSource ? .changed : .inaccessible
              diagnostics.append("\(endpoint.recordID): 연결 대상의 원문을 확인하지 못해 계산 전제에서 제외했습니다.")
            }
          } else { eligible = false }
        }
      }
      edges.append(.init(assertionID: assertion.id, revision: record.revision, subject: subject,
        predicateID: predicateID, object: object, predicateSemanticDigest: meaning, eligibleForInference: eligible))
    }
    diagnostics.sort()
    read.inventory = WikiKnowledgeGraphInventory(concepts: inventory.concepts, assertions: inventory.assertions,
      predicates: inventory.predicates, fingerprint: inventory.fingerprint, diagnostics: diagnostics,
      complete: inventory.complete && diagnostics == inventory.diagnostics, schemaRevision: inventory.schemaRevision,
      profileIdentity: inventory.profileIdentity, schemaReadable: inventory.schemaReadable,
      recordCurrentness: currentness, bindingCurrentness: inventory.bindingCurrentness,
      unresolvedRevisionIDs: inventory.unresolvedRevisionIDs,
      scope: inventory.scope, checkedAt: Date())
    let used = Set(edges.flatMap { [$0.subject] + [$0.object.node].compactMap { $0 } })
      .union(retainedNodes).union(node.map { [$0] } ?? [])
    return .init(profile: profile, vertices: node == nil ? vertices : vertices.filter { used.contains($0.reference) }, edges: edges)
  }

  func validateGraphRead(_ read: WikiKnowledgeGraphRead) async throws {
    try requireKnowledgeAccess()
    let refreshed = try await refresh()
    try requireKnowledgeAccess()
    guard refreshed.revision == read.snapshotRevision else { throw WikiError.changedSource }
    for raw in read.rawRecords.values {
      try Task.checkCancellation()
      guard SourceDigest.sha256(try knowledgeRead(path: raw.relativePath, maximumBytes: 256 * 1024)) == raw.revision else {
        throw WikiError.changedSource
      }
    }
    let revision: String?
    if read.schemaReadable { (_, revision) = try knowledgeGraphSchema() }
    else { revision = try? SourceDigest.sha256(knowledgeRead(path: "_ontology.md", maximumBytes: 65_536)) }
    guard revision == read.inventory.schemaRevision else {
      throw WikiError.changedSource
    }
    // No await follows this gate. A PDF can change while refresh is suspended
    // without changing its owner Markdown; every used premise must be checked
    // against the original again after that suspension, including endpoints.
    for id in read.strictRecordIDs.sorted() {
      try Task.checkCancellation()
      guard let raw = read.rawRecords[id], try knowledgeGraphBindingIsCurrent(raw, validateEvidence: true) else {
        throw WikiError.changedSource
      }
    }
    try requireKnowledgeAccess()
  }

  private func updateGraphProjection(_ read: WikiKnowledgeGraphRead) async throws {
    // A bounded prefix cannot replace a complete derived manifest. Browsing the
    // prefix stays available, while tail records remain preserved in the cache.
    guard read.inventory.complete else { return }
    guard try await projection.ontologyComponentAvailable() else { return }
    if try await projection.ontologyGraphManifestRevision() == read.inventory.fingerprint { return }
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    var edges: [WikiOntologyEdgeProjection] = []
    var dependencies: [String: WikiOntologyDependencyProjection] = [:]
    var records: [WikiOntologyProjectionRecord] = []
    for raw in read.rawRecords.values.sorted(by: { $0.payload.id < $1.payload.id }) {
      try Task.checkCancellation()
      let labels: [WikiConceptLabel]
      if case .concept(let concept) = raw.payload { labels = concept.labels } else { labels = [] }
      var mentions: [WikiOntologyMentionRecord] = []
      for evidence in raw.payload.evidence {
        dependencies[raw.payload.id + "\0source\0" + evidence.source.id] = .init(recordID: raw.payload.id,
          targetKind: "source", targetID: evidence.source.id, revision: evidence.source.indexRevision)
        mentions.append(WikiOntologyMentionRecord(id: evidence.id, sourceID: evidence.source.id,
          sourceRevision: evidence.source.indexRevision, payload: String(decoding: try encoder.encode(evidence), as: UTF8.self)))
      }
      records.append(.init(id: raw.payload.id, revision: raw.revision,
        payload: String(decoding: try raw.record.encoded(), as: UTF8.self), labels: labels, mentions: mentions))
      let binding = raw.record.fields["graphBinding"]?.objectValue
      if let revision = binding?["schemaRevision"]?.stringValue {
        dependencies[raw.payload.id + "\0schema\0_ontology.md"] = .init(recordID: raw.payload.id,
          targetKind: "schema", targetID: "_ontology.md", revision: revision)
      }
      for (id, endpoint) in binding?["endpoints"]?.objectValue ?? [:] {
        if let revision = endpoint.objectValue?["revision"]?.stringValue {
          dependencies[raw.payload.id + "\0endpoint\0" + id] = .init(recordID: raw.payload.id,
            targetKind: "endpoint", targetID: id, revision: revision)
        }
      }
      guard case .assertion(let assertion) = raw.payload,
        case .binary(let subject, let predicateID, let object)? = assertion.form else { continue }
      let digest = binding?["predicateSemanticDigest"]?.stringValue ?? ""
      if !digest.isEmpty {
        dependencies[assertion.id + "\0predicate\0" + predicateID] = .init(recordID: assertion.id,
          targetKind: "predicate", targetID: predicateID, revision: digest)
      }
      edges.append(.init(assertionID: assertion.id, revision: raw.revision,
        subjectKind: subject.kind.rawValue, subjectID: subject.recordID, predicateID: predicateID,
        objectKind: object.node?.kind.rawValue, objectID: object.node?.recordID, valueField: object == .valueField,
        state: assertion.state.rawValue, validationState: read.inventory.recordCurrentness[assertion.id]?.rawValue ?? "unknown",
        predicateDigest: digest))
    }
    try await projection.replaceOntologyRecords(records, manifestRevision: read.inventory.fingerprint,
      graph: .init(edges: edges, dependencies: dependencies.keys.sorted().compactMap { dependencies[$0] },
        profileIdentity: try read.profile?.semanticDigest ?? "absent", complete: read.inventory.complete))
  }

  private static func validateGraphIdentity(_ identity: String?) throws {
    if let identity, identity.isEmpty || identity.utf8.count > 512 || identity.contains("\0") {
      throw WikiError.invalidSource("지식 조회 범위를 확인해 주세요.")
    }
  }

  private static func graphMatches(_ query: String, in values: [String]) -> Bool {
    let key = query.precomposedStringWithCanonicalMapping.lowercased()
    return values.contains { $0.precomposedStringWithCanonicalMapping.lowercased().contains(key) }
  }

  private static func graphNodes(_ inventory: WikiKnowledgeGraphInventory) -> [WikiKnowledgeGraphNode] {
    let concepts = inventory.concepts.map { value in
      WikiKnowledgeGraphNode(reference: .init(kind: .concept, recordID: value.concept.id),
        title: value.concept.labels.first?.preferred ?? value.concept.id, nodeKind: value.concept.effectiveNodeKind,
        state: value.concept.state.rawValue, revision: value.revision, provenance: value.concept.provenance,
        evidenceCurrentness: inventory.recordCurrentness[value.concept.id] ?? .unknown, record: .concept(value))
    }
    let assertions = inventory.assertions.map { value in
      WikiKnowledgeGraphNode(reference: .init(kind: .assertion, recordID: value.assertion.id),
        title: value.assertion.title, nodeKind: nil, state: value.assertion.state.rawValue,
        revision: value.revision, provenance: value.assertion.provenance,
        evidenceCurrentness: inventory.recordCurrentness[value.assertion.id] ?? .unknown, record: .assertion(value))
    }
    return (concepts + assertions).sorted { $0.reference.recordID < $1.reference.recordID }
  }
}

private struct GraphManifest: Encodable {
  let scope: WikiKnowledgeGraphScope
  let sourceScope: String
  let snapshotRevision: String
  let schemaRevision: String?
  let records: [[String]]
  let diagnostics: [String]
}

private struct GraphCursor: Codable {
  let scope: WikiKnowledgeGraphScope
  let query: String?
  let nodeKinds: [WikiKnowledgeNodeKind]
  let recordKinds: [WikiKnowledgeNodeReference.Kind]
  let sourceScope: String
  let snapshotRevision: String
  let schemaRevision: String?
  let afterDocumentID: String
}

public struct WikiKnowledgeMapPage: Sendable {
  public struct Connection: Sendable, Identifiable {
    public let id: String
    public let subject: WikiKnowledgeNodeReference
    public let object: WikiKnowledgeNodeReference
    public let predicate: WikiKnowledgePredicateDefinition
    public let record: WikiKnowledgeAssertionRecord
  }
  public let nodes: [WikiKnowledgeGraphNode]
  public let connections: [Connection]
  public let nextCursor: String?
  public let complete: Bool
  public let omittedConnections: Int
  public let fingerprint: String
}

extension WikiWorkspace {
  private struct MapCursor: Codable {
    let scope: WikiKnowledgeGraphScope
    let focus: WikiKnowledgeNodeReference?
    let query: String
    let depth: Int
    let offset: Int
    let fingerprint: String
    let sourceScope: String
  }

  public func knowledgeMapPage(scope: WikiKnowledgeGraphScope = .init(), focus: WikiKnowledgeNodeReference? = nil,
    query: String = "", depth: Int = 1, cursor: String? = nil, limit: Int = 40
  ) async throws -> WikiKnowledgeMapPage {
    guard (2...60).contains(limit), (1...2).contains(depth), query.utf8.count <= 1024, !query.contains("\0") else {
      throw WikiError.invalidSource("지도 범위 또는 검색어를 확인해 주세요.")
    }
    _ = try focus?.validated()
    var read = try await knowledgeGraphRead(scope: scope, requiredReferences: focus.map { [$0] } ?? [],
      maximumScan: focus == nil ? 32_768 : 2_000)
    let inventory = read.inventory
    let offset: Int
    if let cursor {
      guard cursor.utf8.count <= 8192, let bytes = Data(base64Encoded: cursor),
        let page = try? JSONDecoder().decode(MapCursor.self, from: bytes),
        page.scope == scope, page.focus == focus, page.query == query, page.depth == depth,
        page.fingerprint == inventory.fingerprint, page.sourceScope == knowledgeScopeID, page.offset >= 0 else {
        throw WikiError.changedSource
      }
      offset = page.offset
    } else { offset = 0 }
    let active = Self.graphNodes(inventory).filter { $0.state == "accepted" && !inventory.unresolvedRevisionIDs.contains($0.reference.recordID) }
    let available = Set(active.map(\.reference))
    let definitions = Dictionary(uniqueKeysWithValues: inventory.predicates.map { ($0.id, $0) })
    let possible = inventory.assertions.compactMap { record -> WikiKnowledgeMapPage.Connection? in
      let claim = record.assertion
      guard claim.state == .accepted, !inventory.unresolvedRevisionIDs.contains(claim.id),
        inventory.bindingCurrentness[claim.id] == true, let form = claim.form, case .binary(let subject, let id, let value) = form,
        let object = value.node, available.contains(subject), available.contains(object),
        let predicate = definitions[id] else { return nil }
      return .init(id: claim.id, subject: subject, object: object, predicate: predicate, record: record)
    }.sorted { $0.id < $1.id }

    var included = available
    var reachedLimit = false
    if let focus {
      guard available.contains(focus) else { throw WikiError.changedSource }
      included = [focus]
      // Only current edges may bring another node into a focused neighborhood.
      var frontier: Set<WikiKnowledgeNodeReference> = [focus]
      var seen = Set<String>()
      var remaining = 120
      for _ in 0..<depth {
        var next = Set<WikiKnowledgeNodeReference>()
        for edge in possible where frontier.contains(edge.subject) || frontier.contains(edge.object) {
          guard seen.insert(edge.id).inserted else { continue }
          remaining -= 1
          guard remaining >= 0 else { reachedLimit = true; break }
          if try mapConnectionIsCurrent(edge, read: &read) {
            next.formUnion([edge.subject, edge.object])
          }
        }
        frontier = next.subtracting(included)
        included.formUnion(next)
      }
    }
    let matched = active.filter { node in
      guard included.contains(node.reference) else { return false }
      if node.reference == focus || query.isEmpty { return true }
      if case .concept(let record) = node.record {
        return Self.graphMatches(query, in: record.concept.labels.flatMap { [$0.preferred] + $0.aliases } + [record.concept.domain])
      }
      return Self.graphMatches(query, in: [node.title])
    }
    let size = focus == nil ? limit : max(1, limit - 1)
    let options = matched.filter { $0.reference != focus }
    let visible = options.dropFirst(offset).prefix(size)
    let nodes = active.filter { $0.reference == focus } + visible
    let refs = Set(nodes.map(\.reference))
    var edges: [WikiKnowledgeMapPage.Connection] = []
    var omitted = 0
    for edge in possible where refs.contains(edge.subject) && refs.contains(edge.object) {
      try Task.checkCancellation()
      guard edges.count + omitted < 120 else { omitted += 1; continue }
      if try mapConnectionIsCurrent(edge, read: &read) { edges.append(edge) }
      else { omitted += 1 }
    }
    try await validateGraphRead(read)
    let next = offset + visible.count
    let token = next < options.count ? try JSONEncoder().encode(MapCursor(scope: scope, focus: focus, query: query,
      depth: depth, offset: next, fingerprint: inventory.fingerprint, sourceScope: knowledgeScopeID)).base64EncodedString() : nil
    return .init(nodes: nodes, connections: edges, nextCursor: token,
      complete: inventory.complete && omitted == 0 && token == nil && !reachedLimit,
      omittedConnections: omitted, fingerprint: inventory.fingerprint)
  }

  private func mapConnectionIsCurrent(_ edge: WikiKnowledgeMapPage.Connection, read: inout WikiKnowledgeGraphRead) throws -> Bool {
    for id in [edge.id, edge.subject.recordID, edge.object.recordID] where !read.strictRecordIDs.contains(id) {
      guard let raw = read.rawRecords[id] else { return false }
      do {
        guard try knowledgeGraphBindingIsCurrent(raw, validateEvidence: true) else { return false }
        read.strictRecordIDs.insert(id)
      } catch is CancellationError { throw CancellationError() }
      catch { return false }
    }
    return true
  }
}

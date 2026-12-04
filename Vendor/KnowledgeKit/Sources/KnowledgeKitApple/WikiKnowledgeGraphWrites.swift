import Foundation
import FolioKnowledge

/// What the caller actually reviewed, not a token granting broader access.
public struct WikiKnowledgeGraphReview: Codable, Hashable, Sendable {
  public let schemaRevision: String?
  public let endpointRevisions: [String: String]
  public let predicateSemanticDigest: String?
  public init(schemaRevision: String?, endpointRevisions: [String: String], predicateSemanticDigest: String?) {
    self.schemaRevision = schemaRevision; self.endpointRevisions = endpointRevisions
    self.predicateSemanticDigest = predicateSemanticDigest
  }
}

struct WikiKnowledgeGraphEndpointBinding: Codable, Equatable {
  let reference: WikiKnowledgeNodeReference
  let relativePath: String
  let revision: String
}

struct WikiKnowledgeGraphBinding: Codable, Equatable {
  let schemaRevision: String?
  let predicateID: String?
  let predicateSemanticDigest: String?
  let endpoints: [String: WikiKnowledgeGraphEndpointBinding]
}

extension WikiWorkspace {
  public func readKnowledgeProfile() throws -> (profile: WikiKnowledgeProfile?, revision: String?) {
    try knowledgeGraphSchema()
  }

  func knowledgeGraphSchema() throws -> (profile: WikiKnowledgeProfile?, revision: String?) {
    try requireKnowledgeAccess()
    let path = "_ontology.md", url = root.appendingPathComponent(path)
    guard NSFileVersion.unresolvedConflictVersionsOfItem(at: url)?.isEmpty != false else { throw WikiError.conflict(path) }
    let bytes: Data
    do { bytes = try CoordinatedFiles.read(root: root, path: path, maximumBytes: 65536) }
    catch where Self.graphFileMissing(error) {
      guard !FileManager.default.fileExists(atPath: root.appendingPathComponent("._ontology.md.icloud").path) else {
        throw WikiError.unavailable("관계 정의를 내려받은 뒤 다시 시도해 주세요.")
      }
      return (nil, nil)
    }
    let ontology = try WikiOntology(bytes: bytes)
    if let diagnostic = ontology.knowledgeProfileDiagnostic { throw WikiError.unavailable(diagnostic) }
    let profile = try ontology.knowledgeProfile?.validated()
    return (profile, ontology.revision)
  }

  /// Uses the same source writer; a profile edit and a relation are distinct commits.
  public func prepareKnowledgeProfile(_ profile: WikiKnowledgeProfile, expectedRevision: String?,
    operationID: UUID
  ) async throws -> WikiPreparedEdit {
    _ = try profile.validated()
    let current = try knowledgeGraphSchema()
    guard current.revision == expectedRevision else { throw WikiError.changedSource }
    let bytes: Data
    if let expectedRevision {
      bytes = try CoordinatedFiles.read(root: root, path: "_ontology.md", maximumBytes: 65536)
      guard SourceDigest.sha256(bytes) == expectedRevision else { throw WikiError.changedSource }
    } else { bytes = Data("---\nkind: ontology\ntypes: {}\nrelations: {}\n---\n".utf8) }
    try Self.validateKnowledgeProfileTransition(profile, from: current.profile)
    let replacement = try WikiOntology.replacingKnowledgeProfile(in: bytes, with: profile)
    return try await prepareRawSave(relativePath: "_ontology.md", expectedRevision: expectedRevision,
      replacement: String(decoding: replacement, as: UTF8.self), operationID: operationID)
  }

  public func executeKnowledgeProfile(_ plan: WikiPreparedEdit) async throws -> WikiWriteReceipt {
    guard plan.relativePath == "_ontology.md" else { throw WikiError.changedSource }
    let ontology = try WikiOntology(bytes: plan.replacementBytes)
    guard ontology.knowledgeProfileDiagnostic == nil, let profile = ontology.knowledgeProfile else { throw WikiError.changedSource }
    _ = try profile.validated()
    return try await execute(plan)
  }

  public func knowledgeGraphReview(for assertion: WikiKnowledgeAssertion) async throws -> WikiKnowledgeGraphReview {
    _ = try assertion.validated()
    let snapshot = try await refresh()
    let refs = Self.graphReferences(assertion)
    var revisions: [String: String] = [:]
    for ref in refs {
      let raw = try graphEndpoint(ref, snapshot: snapshot)
      revisions[ref.recordID] = raw.revision
    }
    let schema = try knowledgeGraphSchema()
    let digest: String?
    if let form = assertion.form, case .binary(_, let predicateID, _) = form {
      guard let profile = schema.profile, let definition = profile.predicate(id: predicateID) else {
        throw WikiError.unavailable("관계 정의를 먼저 저장해 주세요.")
      }
      digest = try definition.semanticDigest(profileID: profile.profileID)
    } else { digest = nil }
    return .init(schemaRevision: schema.revision, endpointRevisions: revisions, predicateSemanticDigest: digest)
  }

  /// Checks a relation against a prospective profile without publishing source,
  /// preparing a writer operation or treating this review as permission to write.
  public func validateKnowledgeRelation(_ assertion: WikiKnowledgeAssertion,
    candidateProfile: WikiKnowledgeProfile, expectedSchemaRevision: String?,
    expectedEndpointRevisions: [String: String]
  ) async throws -> WikiKnowledgeGraphReview {
    _ = try assertion.validated()
    guard case .binary(_, let predicateID, _)? = assertion.form else {
      throw WikiError.invalidSource("검사할 관계 주장을 선택해 주세요.")
    }
    let snapshot = try await refresh()
    try requireKnowledgeAccess(); try Task.checkCancellation()
    let schema = try knowledgeGraphSchema()
    guard schema.revision == expectedSchemaRevision, snapshot.ontology?.revision == schema.revision else {
      throw WikiError.changedSource
    }
    try Self.validateKnowledgeProfileTransition(candidateProfile, from: schema.profile)
    guard let definition = candidateProfile.predicate(id: predicateID) else {
      throw WikiError.invalidSource("후보 프로필에 관계 정의가 없습니다.")
    }
    let review = WikiKnowledgeGraphReview(schemaRevision: schema.revision,
      endpointRevisions: expectedEndpointRevisions,
      predicateSemanticDigest: try definition.semanticDigest(profileID: candidateProfile.profileID))
    var conceptBindings: [String: WikiKnowledgeConceptBinding] = [:]
    for id in assertion.conceptIDs {
      let raw = try graphEndpoint(.init(kind: .concept, recordID: id), snapshot: snapshot)
      conceptBindings[id] = .init(relativePath: raw.relativePath, revision: raw.revision)
    }
    try validateKnowledgeConceptBindings(conceptBindings)
    _ = try readKnowledgeEvidence(assertion.allEvidence)
    let binding = try knowledgeRelationBinding(assertion, profile: candidateProfile,
      schemaRevision: schema.revision, snapshot: snapshot, review: review)
    // No await follows these checks. Actual writer preparation/execution still
    // binds the profile revision installed by the separate profile commit.
    try validateKnowledgeGraphBinding(binding, requireSchemaRevision: true, candidateProfile: candidateProfile)
    try validateKnowledgeConceptBindings(conceptBindings)
    _ = try readKnowledgeEvidence(assertion.allEvidence)
    try requireKnowledgeAccess(); try Task.checkCancellation()
    return review
  }

  private static func validateKnowledgeProfileTransition(_ profile: WikiKnowledgeProfile,
    from previous: WikiKnowledgeProfile?) throws {
    _ = try profile.validated()
    guard let previous else { return }
    for existing in previous.predicates {
      guard let next = profile.predicate(id: existing.id),
        try existing.semanticDigest(profileID: previous.profileID)
          == next.semanticDigest(profileID: profile.profileID) else {
        throw WikiError.invalidSource("기존 관계의 뜻을 바꾸거나 없애지 말고 새 관계로 구분해 주세요.")
      }
    }
  }

  func prepareKnowledgeGraphBinding(_ payload: WikiKnowledgeRecordPayload,
    review: WikiKnowledgeGraphReview?
  ) async throws -> WikiKnowledgeGraphBinding? {
    guard case .assertion(let assertion) = payload,
      assertion.form != nil || assertion.revises != nil else { return nil }
    if assertion.form == .text && assertion.revises == nil { return nil }
    guard let review else { throw WikiError.invalidSource("연결할 대상과 관계의 현재 내용을 먼저 확인해 주세요.") }
    let snapshot = try await refresh()
    let schema = try knowledgeGraphSchema()
    guard schema.revision == review.schemaRevision else { throw WikiError.changedSource }
    return try knowledgeRelationBinding(assertion, profile: schema.profile,
      schemaRevision: schema.revision, snapshot: snapshot, review: review)
  }

  private func knowledgeRelationBinding(_ assertion: WikiKnowledgeAssertion, profile: WikiKnowledgeProfile?,
    schemaRevision: String?, snapshot: WikiSnapshot, review: WikiKnowledgeGraphReview
  ) throws -> WikiKnowledgeGraphBinding {
    var endpoints: [String: WikiKnowledgeGraphEndpointBinding] = [:]
    var vertices: [WikiKnowledgeGraphVertex] = []
    for reference in Self.graphReferences(assertion) {
      let raw = try graphEndpoint(reference, snapshot: snapshot)
      guard review.endpointRevisions[reference.recordID] == raw.revision else { throw WikiError.changedSource }
      endpoints[reference.id] = .init(reference: reference, relativePath: raw.relativePath, revision: raw.revision)
      vertices.append(.init(reference: reference, nodeKind: {
        if case .concept(let value) = raw.payload { return value.effectiveNodeKind }
        return nil
      }(), revision: raw.revision))
    }
    guard Set(review.endpointRevisions.keys) == Set(Self.graphReferences(assertion).map(\.recordID)) else {
      throw WikiError.changedSource
    }
    var predicateID: String?, digest: String?
    if let form = assertion.form, case .binary(let subject, let id, let object) = form {
      guard let profile, let definition = profile.predicate(id: id) else {
        throw WikiError.unavailable("관계 정의를 확인해 주세요.")
      }
      let meaning = try definition.semanticDigest(profileID: profile.profileID)
      guard meaning == review.predicateSemanticDigest,
        let subjectKind = vertices.first(where: { $0.reference == subject })?.endpointKind else { throw WikiError.changedSource }
      let targetKind: WikiKnowledgeEndpointKind?
      switch object {
      case .node(let target): targetKind = vertices.first(where: { $0.reference == target })?.endpointKind
      case .valueField: targetKind = .valueField
      }
      guard let targetKind, definition.allows(subject: subjectKind, object: targetKind) else {
        throw WikiError.invalidSource("이 관계에 맞는 대상을 선택해 주세요.")
      }
      predicateID = id; digest = meaning
      if assertion.state == .accepted && assertion.polarity == .affirmed && assertion.conditions.isEmpty
        && assertion.edition == nil && [.broaderReachable, .subclassReachable, .symmetric].contains(definition.rule) {
        try validateNewGraphHierarchy(assertion, profile: profile, snapshot: snapshot)
      }
    }
    return .init(schemaRevision: schemaRevision, predicateID: predicateID,
      predicateSemanticDigest: digest, endpoints: endpoints)
  }

  func validateKnowledgeGraphBinding(_ binding: WikiKnowledgeGraphBinding?, requireSchemaRevision: Bool) throws {
    try validateKnowledgeGraphBinding(binding, requireSchemaRevision: requireSchemaRevision, candidateProfile: nil)
  }

  private func validateKnowledgeGraphBinding(_ binding: WikiKnowledgeGraphBinding?, requireSchemaRevision: Bool,
    candidateProfile: WikiKnowledgeProfile?) throws {
    guard let binding else { return }
    let schema = try knowledgeGraphSchema()
    if let predicateID = binding.predicateID {
      guard let profile = candidateProfile ?? schema.profile, let definition = profile.predicate(id: predicateID),
        try definition.semanticDigest(profileID: profile.profileID) == binding.predicateSemanticDigest else { throw WikiError.changedSource }
    }
    if requireSchemaRevision, schema.revision != binding.schemaRevision { throw WikiError.changedSource }
    for (key, endpoint) in binding.endpoints {
      try requireKnowledgeAccess()
      guard key == endpoint.reference.id, try WikiPath.validate(endpoint.relativePath).hasPrefix("notes/") else { throw WikiError.changedSource }
      let bytes = try knowledgeRead(path: endpoint.relativePath, maximumBytes: 256 * 1024)
      guard SourceDigest.sha256(bytes) == endpoint.revision,
        let metadata = try WikiOntologyRecord.read(bytes: bytes), metadata.recordID == endpoint.reference.recordID else {
        throw WikiError.changedSource
      }
      let value = try WikiKnowledgeRecordPayload.decode(metadata)
      guard value.role == endpoint.reference.kind.rawValue, value.accepted else { throw WikiError.changedSource }
    }
  }

  func knowledgeGraphBindingIsCurrent(_ raw: WikiKnowledgeRawRecord, validateEvidence: Bool = true) throws -> Bool {
    try knowledgeGraphBindingIsCurrent(raw, validateEvidence: validateEvidence, candidateProfile: nil)
  }

  private func knowledgeGraphBindingIsCurrent(_ raw: WikiKnowledgeRawRecord, validateEvidence: Bool,
    candidateProfile: WikiKnowledgeProfile?) throws -> Bool {
    try requireKnowledgeAccess()
    guard SourceDigest.sha256(try knowledgeRead(path: raw.relativePath, maximumBytes: 256 * 1024)) == raw.revision else {
      return false
    }
    if case .assertion(let value) = raw.payload {
      if value.form != nil && value.form != .text || value.revises != nil {
        guard let field = raw.record.fields["graphBinding"] else { return false }
        let binding = try JSONDecoder().decode(WikiKnowledgeGraphBinding.self, from: field.encoded())
        let references = Self.graphReferences(value)
        guard Set(binding.endpoints.keys) == Set(references.map(\.id)),
          binding.endpoints.allSatisfy({ $0.key == $0.value.reference.id }),
          Set(binding.endpoints.values.map(\.reference)) == Set(references) else { return false }
        try validateKnowledgeGraphBinding(binding, requireSchemaRevision: false, candidateProfile: candidateProfile)
        guard binding.predicateID == value.form?.predicateID else { return false }
      }
      let bindings = try conceptBindings(in: raw.record, ids: value.conceptIDs)
      if validateEvidence { try validateKnowledgeConceptBindings(bindings) }
      else {
        for (id, binding) in bindings {
          let bytes = try knowledgeRead(path: binding.relativePath, maximumBytes: 256 * 1024)
          guard SourceDigest.sha256(bytes) == binding.revision,
            let record = try WikiOntologyRecord.read(bytes: bytes), record.recordID == id,
            case .concept(let concept) = try WikiKnowledgeRecordPayload.decode(record), concept.state == .accepted else { return false }
        }
      }
    }
    if validateEvidence { _ = try readKnowledgeEvidence(raw.payload.evidence) }
    return true
  }

  private func graphEndpoint(_ reference: WikiKnowledgeNodeReference, snapshot: WikiSnapshot) throws -> WikiKnowledgeRawRecord {
    _ = try reference.validated()
    guard let document = snapshot.documents.first(where: { $0.id == reference.recordID }),
      let raw = try knowledgeRecord(document, role: reference.kind.rawValue),
      raw.payload.role == reference.kind.rawValue, raw.payload.accepted else { throw WikiError.changedSource }
    return raw
  }

  private static func graphReferences(_ value: WikiKnowledgeAssertion) -> [WikiKnowledgeNodeReference] {
    var references: [WikiKnowledgeNodeReference] = []
    if let form = value.form, case .binary(let subject, _, let object) = form {
      references.append(subject)
      if case .node(let target) = object { references.append(target) }
    }
    if let previous = value.revises { references.append(previous) }
    return Array(Set(references)).sorted { $0.id < $1.id }
  }

  private func validateNewGraphHierarchy(_ assertion: WikiKnowledgeAssertion, profile: WikiKnowledgeProfile,
    snapshot: WikiSnapshot
  ) throws {
    guard let form = assertion.form, case .binary(let subject, let id, let object) = form,
      let target = object.node, let definition = profile.predicate(id: id) else { return }
    // Discover candidate incidence without giving unrelated records validation authority.
    // Current endpoint, meaning and original-evidence checks happen only as the
    // selected weak component is expanded.
    var candidates: [String: (raw: WikiKnowledgeRawRecord, edge: WikiKnowledgeGraphEdge)] = [:]
    var incident: [WikiKnowledgeNodeReference: [String]] = [:]
    for document in snapshot.documents {
      try Task.checkCancellation()
      guard let index = document.knowledgeRecordIndex, index.role == "assertion", !index.malformed else { continue }
      do {
        guard let raw = try knowledgeRecord(document), case .assertion(let value) = raw.payload,
          value.state == .accepted, value.id != assertion.id, value.polarity == .affirmed, value.conditions.isEmpty,
          value.edition == nil, let form = value.form, case .binary(let subject, let id, let object) = form,
          let target = object.node,
          let definition = profile.predicate(id: id),
          [.broaderReachable, .subclassReachable, .symmetric].contains(definition.rule),
          let stored = raw.record.fields["graphBinding"]?.objectValue?["predicateSemanticDigest"]?.stringValue,
          stored == (try definition.semanticDigest(profileID: profile.profileID)) else { continue }
        candidates[value.id] = (raw, .init(assertionID: value.id, revision: raw.revision, subject: subject, predicateID: id,
          object: object, predicateSemanticDigest: stored, eligibleForInference: true))
        incident[subject, default: []].append(value.id)
        if target != subject { incident[target, default: []].append(value.id) }
      } catch is CancellationError { throw CancellationError() }
      catch {
        // An unreadable or malformed record is not an active rule premise.
        // Access revocation remains fatal even when that record was unrelated.
        try requireKnowledgeAccess()
      }
    }
    var edges = [WikiKnowledgeGraphEdge(assertionID: assertion.id, revision: SourceDigest.sha256(try JSONEncoder().encode(assertion)), subject: subject, predicateID: id,
      object: object, predicateSemanticDigest: try definition.semanticDigest(profileID: profile.profileID),
      eligibleForInference: true)]
    var queue = Array(Set([subject, target])).sorted { $0.id < $1.id }
    var selected = Set(queue)
    var checked = Set<String>()
    var cursor = 0
    while cursor < queue.count {
      try Task.checkCancellation()
      let node = queue[cursor]; cursor += 1
      for candidateID in (incident[node] ?? []).sorted() where checked.insert(candidateID).inserted {
        guard checked.count <= 2_000, selected.count + edges.count <= 2_000 else {
          throw WikiError.unavailable("이 연결 범위의 구조 검사를 마치지 못했습니다. 작성 내용은 보존했습니다.")
        }
        guard let candidate = candidates[candidateID] else { continue }
        do {
          guard try knowledgeGraphBindingIsCurrent(candidate.raw, validateEvidence: true, candidateProfile: profile) else { continue }
        } catch is CancellationError { throw CancellationError() }
        catch { try requireKnowledgeAccess(); continue }
        edges.append(candidate.edge)
        for endpoint in [candidate.edge.subject, candidate.edge.object.node].compactMap({ $0 }) {
          if selected.insert(endpoint).inserted { queue.append(endpoint) }
        }
      }
    }
    guard selected.count + edges.count <= 2_000 else {
      throw WikiError.unavailable("이 연결 범위의 구조 검사를 마치지 못했습니다. 작성 내용은 보존했습니다.")
    }
    let vertices = try selected.sorted { $0.id < $1.id }.map { reference -> WikiKnowledgeGraphVertex in
      let raw = try graphEndpoint(reference, snapshot: snapshot)
      return .init(reference: reference, nodeKind: {
        if case .concept(let value) = raw.payload { return value.effectiveNodeKind }
        return nil
      }(), revision: raw.revision)
    }
    let rules = WikiKnowledgeGraphRules(profile: profile, vertices: vertices, edges: edges)
    let report = try rules.validate()
    guard report.complete else { throw WikiError.unavailable("연결 검사를 마치지 못했습니다. 작성 내용은 보존했습니다.") }
    // The resulting affected component must be consistent. A new hierarchy edge
    // can invalidate an older related edge, whose ID alone previously hid that conflict.
    if let issue = report.issues.first {
      throw WikiError.invalidSource(issue.message)
    }
  }

  private static func graphFileMissing(_ error: Error) -> Bool {
    (error as? CocoaError)?.code == .fileNoSuchFile || (error as? CocoaError)?.code == .fileReadNoSuchFile
      || (error as? POSIXError)?.code == .ENOENT
  }
}

extension WikiKnowledgeAssertionForm {
  var predicateID: String? {
    if case .binary(_, let id, _) = self { id } else { nil }
  }
}

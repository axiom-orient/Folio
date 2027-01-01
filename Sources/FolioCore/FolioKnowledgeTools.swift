import FolioOntology
import Foundation
import FolioKnowledge
import FolioKnowledgeApple

/// A host-authorized, context-bound view of the existing knowledge owner.
/// Transport adapters never receive a workspace or source mutation primitive.
@MainActor public final class FolioKnowledgeTools: FolioCommandService {
  let session: FolioSession
  let contextID: UUID
  let workspaceID: UUID
  let access: FolioKnowledgeToolAccess
  let producerID: String
  let origin: KnowledgeProvenance.Origin
  var commandResources = FolioCommandResources()
  var effectInFlight = false
  var activePlanID: UUID?

  init(session: FolioSession, contextID: UUID, access: FolioKnowledgeToolAccess, producerID: String,
    origin: KnowledgeProvenance.Origin = .modelProposal
  ) throws {
    guard let id = session.snapshot?.id else { throw FolioError.noWorkspace }
    guard origin == .modelProposal || origin == .automation else { throw FolioError.invalidConfiguration }
    _ = try KnowledgeProvenance(origin: origin, providerID: producerID,
      inputDigest: String(repeating: "0", count: 64)).validated()
    self.session = session; self.contextID = contextID; workspaceID = id
    self.access = access; self.producerID = producerID; self.origin = origin
  }

  public var descriptors: [FolioKnowledgeToolDescriptor] {
    Self.catalogue(access: access)
  }

  public static func catalogue(access: FolioKnowledgeToolAccess = .readOnly) -> [FolioKnowledgeToolDescriptor] {
    (KnowledgeToolSchema.all + FolioProductToolSchema.all + FolioAnalysisToolSchema.all)
      .filter { access == .readWrite || $0.readOnly }.sorted { $0.name < $1.name }
  }

  public func call(_ name: String, argumentsJSON: String) async throws -> FolioKnowledgeToolResult {
    var mutating = false
    defer { if mutating { effectInFlight = false; activePlanID = nil } }
    do {
      try requireContext()
      guard let descriptor = Self.catalogue(access: .readWrite).first(where: { $0.name == name }) else {
        throw WikiError.invalidSource("알 수 없는 지식 도구입니다.")
      }
      if !descriptor.readOnly {
        guard access == .readWrite else { return try result(name, ["ok": false, "error": ["code": "readOnly", "message": "호스트가 지식 쓰기 권한을 부여하지 않았습니다."]], isError: true) }
        guard !effectInFlight else { throw FolioError.busy }
        effectInFlight = true; activePlanID = nil; mutating = true
      }
      let value: [String: Any]
      switch name {
      case "folio_find": value = try await find(argumentsJSON)
      case "folio_read": value = try await read(argumentsJSON)
      case "folio_query": value = try await query(argumentsJSON)
      case "folio_prepare": value = try await prepare(argumentsJSON)
      case "folio_execute":
        let input = try KnowledgeToolInput(argumentsJSON, allowed: ["planID"], required: ["planID"])
        let id = try input.uuid("planID")
        if let product = try await productExecute(id) { value = product }
        else { value = try await execute(id) }
      case "folio_operation": value = try await operation(argumentsJSON)
      case "folio_discard": value = try await discard(argumentsJSON)
      default:
        if let product = try await productCall(name, argumentsJSON) { value = product }
        else if let analysis = try await analysisCall(name, argumentsJSON) { value = analysis }
        else { throw WikiError.invalidSource("알 수 없는 제품 명령입니다.") }
      }
      try requireContext()
      return try result(name, value)
    } catch is CancellationError { throw CancellationError() }
    catch {
      var value: [String: Any] = ["ok": false, "error": ["code": Self.errorCode(error), "message": error.localizedDescription]]
      if mutating, let id = activePlanID { value["planID"] = id.uuidString.lowercased(); value["next"] = "folio_operation" }
      return try result(name, value, isError: true)
    }
  }

  func requireContext() throws {
    guard session.editingContextID == contextID, session.snapshot?.id == workspaceID else { throw FolioError.changedSource }
    try session.configuration.sourceAccess.validate()
    try Task.checkCancellation()
  }

  func result(_ command: String, _ object: [String: Any], isError: Bool = false) throws -> FolioKnowledgeToolResult {
    try FolioCommandResponse.make(command: command, body: object, namespace: session.configuration.namespace,
      workspaceID: workspaceID, isError: isError)
  }

  private static func errorCode(_ error: Error) -> String {
    if let value = error as? FolioError {
      switch value {
      case .changedSource: return "changedSource"
      case .busy: return "busy"
      case .accountUnavailable: return "accessUnavailable"
      case .recoveryDamaged: return "recoveryDamaged"
      default: return "sessionUnavailable"
      }
    }
    if let value = error as? WikiError {
      switch value {
      case .changedSource: return "changedSource"
      case .invalidSource, .invalidPath: return "invalidInput"
      case .conflict: return "conflict"
      default: return "unavailable"
      }
    }
    return "unavailable"
  }

  private func find(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["query", "kind", "cursor", "documentID"])
    let documentID = try input.string("documentID", maximum: 512)
    let kind = try input.string("kind", maximum: 32)
    var nodeKinds = Set<ConceptKind>()
    if let kind, kind != "assertion" {
      guard let parsed = ConceptKind(rawValue: kind) else { throw WikiError.invalidSource("지식 종류를 확인해 주세요.") }
      nodeKinds.insert(parsed)
    }
    let page = try await session.knowledgeGraphNodes(query: input.string("query"), nodeKinds: nodeKinds,
      recordKinds: kind == "assertion" ? [.assertion] : [],
      documentID: documentID,
      cursor: input.string("cursor", maximum: 16_384), limit: 20)
    try requireContext()
    return ["ok": true, "nodes": page.nodes.map(nodeJSON), "nextCursor": page.nextCursor as Any? ?? NSNull(),
      "complete": page.complete, "diagnostics": page.diagnostics, "selectedDocumentID": documentID as Any? ?? NSNull()]
  }

  private func read(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["node", "evidenceID", "documentID"], required: ["node"])
    let documentID = try input.string("documentID", maximum: 512)
    let ref = try input.reference("node", required: true)!
    let node = try await session.knowledgeGraphNode(ref, documentID: documentID)
    try requireContext()
    if let id = try input.string("evidenceID", maximum: 512) {
      guard let evidence = evidence(node).first(where: { $0.id == id }) else { throw WikiError.invalidSource("이 기록에 연결된 근거만 열 수 있습니다.") }
      let quote = try await session.readKnowledgeEvidence(evidence)
      try requireContext()
      return evidenceMetadata(evidence).merging(["ok": true, "node": referenceJSON(ref), "text": quote,
        "origin": "verifiedQuotation", "quotationVerified": true, "selectedDocumentID": documentID as Any? ?? NSNull()]) { _, value in value }
    }
    let profile = try await session.readKnowledgeProfile()
    try requireContext()
    return ["ok": true, "node": nodeJSON(node), "predicates": try jsonObject(profile.profile?.predicates ?? OntologyProfile.personal.predicates),
      "profileRevision": profile.revision as Any? ?? NSNull(), "selectedDocumentID": documentID as Any? ?? NSNull()]
  }

  private func query(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["node", "to", "cursor", "documentID", "name", "conceptID"])
    if input.fields["name"] != nil || input.fields["conceptID"] != nil {
      guard input.fields.keys.allSatisfy({ ["name", "conceptID", "cursor"].contains($0) }) else {
        throw WikiError.invalidSource("개념 이름 조회는 자료함 전체에 적용됩니다. 문서 범위는 node로 조회해 주세요.")
      }
      return try await contextQuery(input)
    }
    let documentID = try input.string("documentID", maximum: 512)
    let ref = try input.reference("node", required: true)!
    if let target = try input.reference("to") {
      guard input.fields["cursor"] == nil else { throw WikiError.invalidSource("경로 조회에는 관계 페이지 cursor를 사용할 수 없습니다.") }
      let value = try await session.knowledgeGraphPaths(from: ref, to: target, maxDepth: 3, documentID: documentID)
      try requireContext()
      return ["ok": true, "from": referenceJSON(ref), "to": referenceJSON(target), "complete": value.complete,
        "paths": value.result.paths.map { $0.steps.map(stepJSON) }, "diagnostics": value.inventory.diagnostics + value.result.diagnostics,
        "maximumDepth": value.maximumDepth, "atomicSnapshot": false, "selectedDocumentID": documentID as Any? ?? NSNull()]
    }
    let value = try await session.knowledgeGraphRelations(node: ref, documentID: documentID)
    try requireContext()
    let direct = value.inventory.directRelations(involving: ref)
    let count = max(direct.count, value.result.relations.count)
    let page = try queryPage(input, count: count, fingerprint: value.inventory.fingerprint, node: ref, documentID: documentID)
    let offset = page.offset
    let relations = value.result.relations.dropFirst(offset).prefix(20).map { relation -> [String: Any] in
      ["subject": referenceJSON(relation.subject), "predicateID": relation.predicateID,
        "object": referenceJSON(relation.object), "direct": relation.direct, "proof": relation.proof.map(stepJSON)]
    }
    let end = offset + 20
    let next = page.next
    let omitted = max(0, direct.count - end) + max(0, value.result.relations.count - end)
    return ["ok": true, "node": referenceJSON(ref), "directClaims": direct.dropFirst(offset).prefix(20).map { assertionJSON($0.assertion) },
      "relations": relations, "complete": value.complete && next == nil, "coverageComplete": value.complete,
      "nextCursor": next as Any? ?? NSNull(), "omittedCount": omitted,
      "diagnostics": value.inventory.diagnostics + value.result.diagnostics, "issues": value.validation.issues.map(\.message),
      "maximumDepth": value.maximumDepth, "atomicSnapshot": false, "selectedDocumentID": documentID as Any? ?? NSNull()]
  }

  private func contextQuery(_ input: KnowledgeToolInput) async throws -> [String: Any] {
    let name = try input.string("name", maximum: 512, required: true)!
    let id = try input.string("conceptID", maximum: 512)
    let context = try await session.knowledgeContext(name, conceptID: id)
    try requireContext()
    let inventory = context.inventory
    let count = max(context.choices.count, context.claims.count, context.relations.count,
      context.inferences.count, context.classification.count, context.conflicts.count)
    let fingerprint = try inventory?.fingerprint ?? SourceDigest.sha256(JSONEncoder().encode(context.choices.map(\.id)))
    let page = try queryPage(input, count: count, fingerprint: fingerprint,
      node: id.map { .init(kind: .concept, recordID: $0) }, name: name)
    func slice<T>(_ rows: [T]) -> ArraySlice<T> { rows.dropFirst(page.offset).prefix(20) }

    // Return only the selected meaning and its statements. Original text is read by folio_read.
    func statement(_ claim: WikiKnowledgeAssertion) -> [String: Any] {
      var row = assertionJSON(claim)
      row["currentness"] = inventory?.recordCurrentness[claim.id]?.rawValue
      row["reviewState"] = inventory?.reviewState(for: claim.id).rawValue
      row["evidenceIDs"] = claim.allEvidence.map(\.id)
      if case .binary(let subject, let predicate, let object) = claim.form {
        row["predicate"] = inventory?.predicates.first { $0.id == predicate }?.label
        let other = subject.recordID == context.concept?.id ? object.node : subject
        row["otherName"] = inventory?.concepts.first { $0.concept.id == other?.recordID }?.concept.labels.first?.preferred
      }
      return row
    }
    func conclusion(_ predicate: PredicateDefinition, _ subject: WikiKnowledgeConcept,
      _ object: WikiKnowledgeConcept, _ premises: [WikiKnowledgeAssertion], direct: Bool) -> [String: Any] {
      ["subjectID": subject.id, "subjectName": subject.labels[0].preferred, "predicateID": predicate.id,
        "predicate": predicate.label, "objectID": object.id, "objectName": object.labels[0].preferred,
        "direct": direct, "premiseIDs": premises.map(\.id)]
    }
    var body: [String: Any] = ["ok": true, "atomicSnapshot": false, "selectedDocumentID": NSNull(),
      "choices": try jsonObject(Array(slice(context.choices))),
      "coverageComplete": context.complete, "complete": context.complete && page.next == nil,
      "nextCursor": page.next as Any? ?? NSNull(), "diagnostics": context.diagnostics]
    if let concept = context.concept, let inventory,
      let record = inventory.concepts.first(where: { $0.concept.id == concept.id }) {
      var selected: [String: Any] = ["id": concept.id, "domain": concept.domain, "labels": try jsonObject(concept.labels),
        "nodeKind": concept.effectiveNodeKind.rawValue, "revision": record.revision, "evidenceIDs": concept.mentions.map(\.evidence.id)]
      selected["currentness"] = inventory.recordCurrentness[concept.id]?.rawValue
      selected["origin"] = concept.provenance?.origin.rawValue
      selected["definitionOrigin"] = concept.definition?.origin.rawValue
      if concept.definition?.origin == .unquoted { selected["definition"] = concept.definition?.text }
      body["concept"] = selected
      body["claims"] = slice(context.claims).map(statement)
      body["relations"] = slice(context.relations).map(statement)
      body["inferences"] = slice(context.inferences).map { conclusion($0.predicate, concept, $0.object, $0.premises, direct: false) }
      body["classification"] = slice(context.classification).map { conclusion($0.predicate, $0.subject, concept, $0.premises, direct: $0.direct) }
      body["conflicts"] = slice(context.conflicts).map { ["affirmed": $0.affirmed.map(\.id), "negated": $0.negated.map(\.id)] }
    }
    return body
  }

  private struct RelationCursor: Codable {
    let node: RecordReference?
    let documentID: String?
    let name: String?
    let fingerprint: String
    let offset: Int
  }

  private func queryPage(_ input: KnowledgeToolInput, count: Int, fingerprint: String,
    node: RecordReference?, documentID: String? = nil, name: String? = nil
  ) throws -> (offset: Int, next: String?) {
    var offset = 0
    if let cursor = try input.string("cursor", maximum: 16_384) {
      guard let data = Data(base64Encoded: cursor), data.count <= 4096,
        let parsed = try? JSONDecoder().decode(RelationCursor.self, from: data) else {
        throw WikiError.invalidSource("관계 페이지를 다시 열어 주세요.")
      }
      guard parsed.node == node, parsed.documentID == documentID, parsed.name == name,
        parsed.fingerprint == fingerprint, parsed.offset <= count else { throw WikiError.changedSource }
      guard parsed.offset >= 0, parsed.offset <= 32_768, parsed.offset.isMultiple(of: 20) else {
        throw WikiError.invalidSource("관계 페이지 한도를 확인해 주세요.")
      }
      offset = parsed.offset
    }
    let next = RelationCursor(node: node, documentID: documentID, name: name, fingerprint: fingerprint, offset: offset + 20)
    return (offset, offset + 20 < count ? try JSONEncoder().encode(next).base64EncodedString() : nil)
  }

  func referenceJSON(_ ref: RecordReference) -> [String: String] { ["kind": ref.kind.rawValue, "recordID": ref.recordID] }
  func jsonObject<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) }
  func evidence(_ node: WikiKnowledgeGraphNode) -> [WikiKnowledgeEvidence] {
    switch node.record { case .concept(let row): row.concept.mentions.map(\.evidence); case .assertion(let row): row.assertion.allEvidence }
  }
  func evidenceMetadata(_ value: WikiKnowledgeEvidence) -> [String: Any] {
    var result: [String: Any] = ["evidenceID": value.id, "sourceTitle": value.source.title,
      "documentID": value.source.documentID, "sourceRevision": value.source.revision, "location": value.displayLocation,
      "extraction": value.pdfRegion?.kind.rawValue ?? (value.source.kind == .markdown ? "markdown" : "textLayer")]
    if let producer = value.pdfRegion?.producer { result["producer"] = producer }
    return result
  }
  func nodeJSON(_ node: WikiKnowledgeGraphNode) -> [String: Any] {
    let title: String
    if case .assertion(let row) = node.record, row.assertion.statement.origin != .unquoted { title = "원문 근거가 있는 주장" }
    else { title = node.title }
    var object: [String: Any] = ["reference": referenceJSON(node.reference), "title": title,
      "revision": node.revision, "state": node.state, "currentness": node.evidenceCurrentness.rawValue]
    if let kind = node.nodeKind { object["nodeKind"] = kind.rawValue }
    if let origin = node.provenance?.origin { object["origin"] = origin.rawValue }
    object["evidence"] = evidence(node).map(evidenceMetadata)
    switch node.record {
    case .concept(let row):
      object["labels"] = row.concept.labels.map { ["language": $0.language, "name": $0.preferred, "aliases": $0.aliases] as [String: Any] }
      object["domain"] = row.concept.domain
      if let definition = row.concept.definition, definition.origin == .unquoted { object["definition"] = definition.text }
    case .assertion(let row): object["claim"] = assertionJSON(row.assertion)
    }
    return object
  }
  func assertionJSON(_ assertion: WikiKnowledgeAssertion) -> [String: Any] {
    var value: [String: Any] = ["reference": referenceJSON(.init(kind: .assertion, recordID: assertion.id)),
      "state": assertion.state.rawValue, "conceptIDs": assertion.conceptIDs, "polarity": assertion.polarity.rawValue]
    // Saved quotations require the dedicated evidence reader, even when the
    // record itself is current. Unquoted text is the person's/model's claim.
    if assertion.statement.origin == .unquoted { value["statement"] = assertion.statement.text }
    value["statementOrigin"] = assertion.statement.origin.rawValue
    if let previous = assertion.revises { value["revises"] = referenceJSON(previous) }
    if let origin = assertion.provenance?.origin { value["origin"] = origin.rawValue }
    if case .binary(let subject, let predicateID, let object)? = assertion.form {
      value["subject"] = referenceJSON(subject); value["predicateID"] = predicateID
      if let target = object.node { value["object"] = referenceJSON(target) } else { value["valueField"] = true }
    }
    func fieldJSON(_ field: WikiKnowledgeAssertionText) -> [String: Any] {
      var entry: [String: Any] = ["origin": field.origin.rawValue]
      if field.origin == .unquoted {
        entry["text"] = field.text
      } else {
        entry["evidenceIDs"] = (try? assertion.sourceEvidence(for: field).map(\.id)) ?? []
      }
      return entry
    }
    value["conditions"] = assertion.conditions.map(fieldJSON)
    value["value"] = assertion.value.map(fieldJSON)
    value["unit"] = assertion.unit.map(fieldJSON)
    value["edition"] = assertion.edition.map(fieldJSON)
    return value
  }
  func stepJSON(_ step: ProofStep) -> [String: Any] {
    ["assertionID": step.assertionID, "revision": step.revision, "subject": referenceJSON(step.subject),
      "predicateID": step.predicateID, "object": referenceJSON(step.object), "reversed": step.reversed]
  }
}

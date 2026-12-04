import Foundation
import FolioKnowledge
import FolioKnowledgeApple

/// A bounded host checkpoint, not a source ledger or an automatic retry queue.
struct KnowledgeToolPlan: Codable {
  let version: Int
  let id: UUID
  let workspaceID: UUID
  let inputJSON: String
  let reference: WikiKnowledgeNodeReference
  let action: String
  let concept: WikiKnowledgeConcept?
  let assertion: WikiKnowledgeAssertion?
  let path: String?
  let expectedRevision: String?
  let profile: WikiKnowledgeProfile?
  let profileOperationID: UUID?
  var schemaRevision: String?
  let endpointRevisions: [String: String]
  let predicateDigest: String?
  var profileEdit: Data?
  var profileSubmitted = false
  var primaryEdit: Data?
  var preparingPrimary = false
  var primarySubmitted = false
}

extension FolioKnowledgeTools {
  func save(_ plan: KnowledgeToolPlan) throws {
    try requireContext()
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    try session.storeKnowledgeToolCheckpoint(encoder.encode(plan), id: plan.id, contextID: contextID)
  }

  func load(_ id: UUID) throws -> KnowledgeToolPlan? {
    try requireContext()
    guard let data = try session.knowledgeToolCheckpoint(id, contextID: contextID) else { return nil }
    let plan = try JSONDecoder().decode(KnowledgeToolPlan.self, from: data)
    guard plan.version == 1, plan.id == id, plan.workspaceID == workspaceID else { throw FolioError.recoveryDamaged }
    return plan
  }

  func prepare(_ json: String) async throws -> [String: Any] {
    if let fields = try WikiJSONValue.parse(Data(json.utf8)).objectValue, fields["retryPlanID"] != nil {
      let input = try KnowledgeToolInput(json, allowed: ["retryPlanID"], required: ["retryPlanID"])
      let oldID = try input.uuid("retryPlanID")
      if let product = try await productRetry(oldID) { return product }
      guard let old = try load(oldID), try await primaryObservation(old) == "needsPreparation" else {
        throw WikiError.conflict("미관측이 확인된 준비만 다시 준비할 수 있습니다. 원래 operation을 먼저 확인해 주세요.")
      }
      if old.profileSubmitted, let bytes = old.profileEdit {
        let edit = try WikiPreparedEdit(checkpoint: bytes)
        let state = try await observation(edit)
        if state == "committed" {
          guard try await session.readKnowledgeProfile().revision == edit.resultRevision else { throw WikiError.changedSource }
        } else if state != "notObserved" { throw WikiError.changedSource }
      }
      let value = try await createPlan(old.inputJSON, reusing: old)
      try session.storeKnowledgeToolCheckpoint(nil, id: oldID, contextID: contextID)
      return value
    }
    return try await createPlan(json, reusing: nil)
  }

  private func createPlan(_ json: String, reusing old: KnowledgeToolPlan?) async throws -> [String: Any] {
    let header = try KnowledgeToolInput(json, allowed: ["action", "node", "expectedRevision", "name", "definition", "aliases", "domain", "nodeKind", "statement", "conceptIDs", "subject", "object", "predicateID", "predicate", "conditions"], required: ["action"])
    let action = try header.string("action", maximum: 16, required: true)!
    let allowed: Set<String>
    switch action {
    case "concept": allowed = ["action", "node", "expectedRevision", "name", "definition", "aliases", "domain", "nodeKind"]
    case "thought": allowed = ["action", "node", "expectedRevision", "statement", "conceptIDs"]
    case "relation": allowed = ["action", "node", "expectedRevision", "subject", "object", "predicateID", "predicate", "conditions"]
    case "retire": allowed = ["action", "node", "expectedRevision"]
    default: throw WikiError.invalidSource("지원하지 않는 지식 변경입니다.")
    }
    let input = try KnowledgeToolInput(json, allowed: allowed, required: ["action"])
    let target = try input.reference("node", required: action == "retire")
    let expected = try input.string("expectedRevision", maximum: 64, required: target != nil)
    if target == nil, expected != nil { throw WikiError.invalidSource("수정 대상 없이 revision을 지정할 수 없습니다.") }
    var current: WikiKnowledgeGraphNode?
    if let target {
      if session.isDirty, session.selectedDocument?.id == target.recordID { throw WikiError.conflict("열려 있는 수동 편집 초안을 먼저 보존하고 정리해 주세요.") }
      let value = try await session.knowledgeGraphNode(target)
      try requireContext()
      guard value.revision == expected else { throw WikiError.changedSource }
      current = value
    }
    let id = UUID()
    let recordID = old?.reference.recordID ?? target?.recordID ?? UUID().uuidString.lowercased()
    let canonical = try WikiJSONValue.parse(Data(json.utf8)).encoded()
    let provenance = WikiKnowledgeProvenance(origin: origin, providerID: producerID,
      inputDigest: SourceDigest.sha256(canonical))
    var concept: WikiKnowledgeConcept?
    var assertion: WikiKnowledgeAssertion?
    var path: String?
    var profileToSave: WikiKnowledgeProfile?
    var schemaRevision: String?
    var endpointRevisions: [String: String] = [:]
    var predicateDigest: String?
    let reference: WikiKnowledgeNodeReference
    if action == "concept" {
      let name = try input.string("name", maximum: 512, required: true)!
      var previous: WikiKnowledgeConcept?
      if let current {
        guard case .concept(let row) = current.record, Self.editable(row.concept) else { throw WikiError.invalidSource("개인 개념만 이 도구로 수정할 수 있습니다.") }
        previous = row.concept; path = row.relativePath
      }
      let kind: WikiKnowledgeNodeKind
      if let raw = try input.string("nodeKind", maximum: 32) {
        guard let value = WikiKnowledgeNodeKind(rawValue: raw) else { throw WikiError.invalidSource("개념 종류를 확인해 주세요.") }
        kind = value
      } else { kind = previous?.effectiveNodeKind ?? .concept }
      guard previous.map({ $0.effectiveNodeKind == kind }) ?? true else { throw WikiError.invalidSource("기존 개념 종류는 바꿀 수 없습니다.") }
      let definition: WikiKnowledgeAssertionText?
      if let text = try input.string("definition") { definition = text.isEmpty ? nil : .init(text: text, citations: [], origin: .unquoted) }
      else { definition = previous?.definition }
      var labels = previous?.labels ?? [.init(language: "und", preferred: name)]
      labels[0] = .init(language: labels[0].language, preferred: name,
        aliases: try input.strings("aliases", maximumCount: 64, maximumBytes: 512) ?? labels[0].aliases)
      concept = .init(id: recordID, domain: try input.string("domain", maximum: 256) ?? previous?.domain ?? "",
        labels: labels, mentions: [], state: previous?.state ?? .accepted, nodeKind: kind,
        definition: definition, provenance: previous?.provenance ?? provenance)
      reference = .init(kind: .concept, recordID: recordID)
    } else if action == "thought" {
      let statement = try input.string("statement", required: true)!
      var previous: WikiKnowledgeAssertion?
      if let current {
        guard case .assertion(let row) = current.record, Self.editable(row.assertion), row.assertion.form == .text else {
          throw WikiError.invalidSource("개인 문장만 이 도구로 수정할 수 있습니다.")
        }
        previous = row.assertion; path = row.relativePath
      }
      assertion = .init(id: recordID, statement: .init(text: statement, citations: [], origin: .unquoted),
        conceptIDs: try input.strings("conceptIDs", maximumCount: 32, maximumBytes: 512) ?? previous?.conceptIDs ?? [],
        evidence: [], state: previous?.state ?? .accepted, form: .text, provenance: previous?.provenance ?? provenance)
      reference = .init(kind: .assertion, recordID: recordID)
    } else if action == "relation" {
      let subject = try input.reference("subject", required: true)!, object = try input.reference("object", required: true)!
      var previous: WikiKnowledgeAssertion?
      if let current {
        guard case .assertion(let row) = current.record, Self.editable(row.assertion),
          case .binary? = row.assertion.form else { throw WikiError.invalidSource("개인 연결만 이 도구로 수정할 수 있습니다.") }
        previous = row.assertion; path = row.relativePath
      }
      let subjectNode = try await session.knowledgeGraphNode(subject)
      let objectNode = try await session.knowledgeGraphNode(object)
      let schema = try await session.readKnowledgeProfile()
      try requireContext()
      var profile = schema.profile ?? .personal
      schemaRevision = schema.revision
      let predicateID: String
      if let definitionValue = input.fields["predicate"] {
        guard input.fields["predicateID"] == nil else { throw WikiError.invalidSource("기존 관계 ID와 새 정의를 동시에 지정할 수 없습니다.") }
        let definitionInput = try KnowledgeToolInput(String(decoding: definitionValue.encoded(), as: UTF8.self), allowed: ["label", "definition"], required: ["label", "definition"])
        if let old, let previousAssertion = old.assertion, case .binary(_, let savedID, _)? = previousAssertion.form { predicateID = savedID }
        else { predicateID = "urn:folio:predicate:" + id.uuidString.lowercased() }
        let proposed = WikiKnowledgePredicateDefinition(id: predicateID,
          label: try definitionInput.string("label", maximum: 512, required: true)!,
          definition: try definitionInput.string("definition", required: true)!,
          subjectKinds: [endpointKind(subjectNode)], objectKinds: [endpointKind(objectNode)])
        if let saved = profile.predicate(id: predicateID) {
          guard try saved.semanticDigest(profileID: profile.profileID) == proposed.semanticDigest(profileID: profile.profileID) else { throw WikiError.changedSource }
        } else { profile = .init(profileID: profile.profileID, predicates: profile.predicates + [proposed]); profileToSave = profile }
      } else { predicateID = try input.string("predicateID", maximum: 512, required: true)! }
      guard let definition = profile.predicate(id: predicateID), definition.allows(subject: endpointKind(subjectNode), object: endpointKind(objectNode)) else {
        throw WikiError.invalidSource("관계 정의와 대상 종류가 맞지 않습니다. folio_read의 현재 관계 정의를 사용해 주세요.")
      }
      if schema.profile == nil { profileToSave = profile }
      endpointRevisions = [subject.recordID: subjectNode.revision]
      endpointRevisions[object.recordID] = objectNode.revision
      predicateDigest = try definition.semanticDigest(profileID: profile.profileID)
      let ids = Set([subject, object].filter { $0.kind == .concept }.map(\.recordID)).sorted()
      assertion = .init(id: recordID, statement: .init(text: definition.label, citations: [], origin: .unquoted),
        polarity: .affirmed, conceptIDs: ids,
        conditions: (try input.strings("conditions", maximumCount: 32, maximumBytes: 2048) ?? previous?.conditions.map(\.text) ?? []).map { .init(text: $0, citations: [], origin: .unquoted) },
        evidence: [], state: previous?.state ?? .accepted, form: .binary(subject: subject, predicateID: predicateID, object: .node(object)),
        provenance: previous?.provenance ?? provenance)
      _ = try await session.validateKnowledgeRelation(assertion!, candidateProfile: profile,
        expectedSchemaRevision: schemaRevision, expectedEndpointRevisions: endpointRevisions)
      try requireContext()
      reference = .init(kind: .assertion, recordID: recordID)
    } else {
      guard let target, let current else { throw WikiError.invalidSource("철회할 기록을 선택해 주세요.") }
      reference = target
      switch current.record { case .concept(let row): path = row.relativePath; case .assertion(let row): path = row.relativePath }
    }
    var plan = KnowledgeToolPlan(version: 1, id: id, workspaceID: workspaceID, inputJSON: json, reference: reference,
      action: action, concept: concept, assertion: assertion, path: path, expectedRevision: expected,
      profile: profileToSave, profileOperationID: profileToSave == nil ? nil : UUID(), schemaRevision: schemaRevision,
      endpointRevisions: endpointRevisions, predicateDigest: predicateDigest)
    try save(plan)
    activePlanID = id
    if let profile = plan.profile, let operationID = plan.profileOperationID {
      let edit = try await session.prepareKnowledgeProfile(profile, expectedRevision: plan.schemaRevision, operationID: operationID)
      plan.profileEdit = try JSONEncoder().encode(edit)
      try save(plan)
    } else { try await preparePrimary(&plan) }
    return try preview(plan)
  }

  private static func editable(_ value: WikiKnowledgeConcept) -> Bool {
    (value.provenance?.origin == .userAuthored || value.provenance?.origin == .modelProposal || value.provenance?.origin == .automation) && value.mentions.isEmpty
      && (value.definition == nil || value.definition?.origin == .unquoted)
  }
  private static func editable(_ value: WikiKnowledgeAssertion) -> Bool {
    (value.provenance?.origin == .userAuthored || value.provenance?.origin == .modelProposal || value.provenance?.origin == .automation) && value.statement.origin == .unquoted
      && value.evidence.isEmpty && value.value == nil && value.unit == nil && value.edition == nil && value.revises == nil
      && value.conditions.allSatisfy { $0.origin == .unquoted }
  }
  private func endpointKind(_ node: WikiKnowledgeGraphNode) -> WikiKnowledgeEndpointKind {
    node.nodeKind.map(WikiKnowledgeEndpointKind.init) ?? .assertion
  }

  private func preparePrimary(_ plan: inout KnowledgeToolPlan) async throws {
    plan.preparingPrimary = true; try save(plan)
    let edit: WikiPreparedEdit
    if plan.action == "retire" {
      edit = try await session.prepareKnowledgeRetirement(plan.reference, expectedRevision: plan.expectedRevision!, operationID: plan.id)
    } else if let concept = plan.concept {
      edit = try await session.prepareKnowledgeConcept(concept, relativePath: plan.path, expectedRevision: plan.expectedRevision, operationID: plan.id)
    } else if let assertion = plan.assertion {
      let review: WikiKnowledgeGraphReview?
      if case .binary? = assertion.form {
        review = .init(schemaRevision: plan.schemaRevision, endpointRevisions: plan.endpointRevisions, predicateSemanticDigest: plan.predicateDigest)
      } else { review = nil }
      edit = try await session.prepareKnowledgeAssertion(assertion, relativePath: plan.path, expectedRevision: plan.expectedRevision,
        graphReview: review, operationID: plan.id)
    } else { throw FolioError.recoveryDamaged }
    plan.primaryEdit = try JSONEncoder().encode(edit); plan.preparingPrimary = false
    try save(plan)
  }

  private func preview(_ plan: KnowledgeToolPlan) throws -> [String: Any] {
    var value: [String: Any] = ["ok": true, "status": "prepared", "planID": plan.id.uuidString.lowercased(),
      "operationID": plan.id.uuidString.lowercased(), "node": referenceJSON(plan.reference),
      "action": plan.action, "profileChange": plan.profile != nil, "sourceChanged": false]
    var preparedConcept = plan.concept
    if plan.concept != nil, let bytes = plan.primaryEdit,
      let record = try WikiOntologyRecord.read(bytes: WikiPreparedEdit(checkpoint: bytes).replacementBytes) {
      preparedConcept = try JSONDecoder().decode(WikiKnowledgeConcept.self, from: record.encoded())
    }
    if let concept = preparedConcept {
      value["preview"] = ["name": concept.labels[0].preferred, "nodeKind": concept.effectiveNodeKind.rawValue,
        "definition": concept.definition?.text as Any? ?? NSNull(), "domain": concept.domain, "aliases": concept.labels[0].aliases]
    } else if let assertion = plan.assertion { value["preview"] = assertionJSON(assertion) }
    else { value["preview"] = ["state": "retired", "contentPreserved": true] }
    if let bytes = plan.primaryEdit { value["resultRevision"] = try WikiPreparedEdit(checkpoint: bytes).resultRevision }
    if let bytes = plan.profileEdit { value["profileOperationID"] = try WikiPreparedEdit(checkpoint: bytes).operationID.uuidString.lowercased() }
    if let profile = plan.profile { value["profilePreview"] = try jsonObject(profile) }
    return value
  }

  func execute(_ id: UUID) async throws -> [String: Any] {
    activePlanID = id
    guard var plan = try load(id) else { return try await observedReceipt(id) }
    if plan.primarySubmitted || plan.preparingPrimary { return try await observationJSON(plan) }
    if let bytes = plan.profileEdit {
      let edit = try WikiPreparedEdit(checkpoint: bytes)
      if plan.profileSubmitted {
        guard try await observation(edit) == "committed" else { return try await observationJSON(plan) }
      } else {
        plan.profileSubmitted = true; try save(plan)
        do { _ = try await session.executeKnowledgeProfile(edit) }
        catch is CancellationError { throw CancellationError() }
        catch { return try await observationJSON(plan) }
      }
      let schema = try await session.readKnowledgeProfile()
      try requireContext()
      guard schema.revision == edit.resultRevision else { throw WikiError.changedSource }
      plan.schemaRevision = schema.revision
      try save(plan)
      if plan.primaryEdit == nil { try await preparePrimary(&plan) }
    }
    guard let bytes = plan.primaryEdit else { return try await observationJSON(plan) }
    let edit = try WikiPreparedEdit(checkpoint: bytes)
    plan.primarySubmitted = true; try save(plan)
    do {
      switch plan.reference.kind {
      case .concept: _ = try await session.executeKnowledgeConcept(edit)
      case .assertion: _ = try await session.executeKnowledgeAssertion(edit)
      }
    } catch is CancellationError { throw CancellationError() }
    catch { return try await observationJSON(plan) }
    return try await observationJSON(plan)
  }

  /// Receipt first; source observation never turns an unknown outcome into a retry.
  private func observation(_ edit: WikiPreparedEdit) async throws -> String {
    let status = try await session.knowledgeProfileOperationStatus(operationID: edit.operationID)
    try requireContext()
    if status.state == .committed {
      guard let receipt = status.receipt, receipt.operationID == edit.operationID,
        receipt.relativePath == edit.relativePath, receipt.sourceRevision == edit.resultRevision else { throw FolioError.recoveryDamaged }
      return "committed"
    }
    let current = try await session.knowledgeToolSourceRevision(path: edit.relativePath, contextID: contextID)
    try requireContext()
    if current == edit.resultRevision { return "applied" }
    if status.state == .notObserved, current == edit.expectedRevision { return "notObserved" }
    return "uncertain"
  }

  private func primaryObservation(_ plan: KnowledgeToolPlan) async throws -> String {
    if let bytes = plan.primaryEdit {
      let state = try await observation(WikiPreparedEdit(checkpoint: bytes))
      if state == "notObserved" { return plan.primarySubmitted ? "needsPreparation" : "prepared" }
      return state
    }
    let status = try await session.knowledgeProfileOperationStatus(operationID: plan.id)
    try requireContext()
    if status.state == .committed { return "committed" }
    if status.state == .uncertain { return "uncertain" }
    let path = plan.path ?? "notes/" + plan.reference.recordID + ".md"
    guard try await session.knowledgeToolSourceRevision(path: path, contextID: contextID) == plan.expectedRevision else { return "uncertain" }
    if plan.profileSubmitted, let bytes = plan.profileEdit {
      let state = try await observation(WikiPreparedEdit(checkpoint: bytes))
      if state == "uncertain" || state == "applied" { return "uncertain" }
      if state == "notObserved" { return "needsPreparation" }
    }
    return plan.preparingPrimary || (plan.profile != nil && plan.profileEdit == nil) ? "needsPreparation" : "prepared"
  }

  private func observationJSON(_ plan: KnowledgeToolPlan) async throws -> [String: Any] {
    let state = try await primaryObservation(plan)
    var value: [String: Any] = ["ok": true, "status": state, "planID": plan.id.uuidString.lowercased(),
      "operationID": plan.id.uuidString.lowercased(), "node": referenceJSON(plan.reference)]
    if let bytes = plan.profileEdit {
      let edit = try WikiPreparedEdit(checkpoint: bytes)
      value["profileOperationID"] = edit.operationID.uuidString.lowercased()
      value["profileStatus"] = try await observation(edit)
    }
    if state == "committed" {
      let receipt = try await session.knowledgeProfileOperationStatus(operationID: plan.id)
      if let result = receipt.receipt { value["receipt"] = try jsonObject(result) }
      // The durable domain receipt remains the authority after this duplicate
      // preview/checkpoint is removed. A repeated execute only observes it.
      try session.storeKnowledgeToolCheckpoint(nil, id: plan.id, contextID: contextID)
    } else if state == "uncertain" || state == "applied" { value["next"] = "folio_operation" }
    return value
  }

  private func observedReceipt(_ id: UUID) async throws -> [String: Any] {
    let status = try await session.knowledgeProfileOperationStatus(operationID: id)
    try requireContext()
    var value: [String: Any] = ["ok": true, "status": status.state.rawValue, "operationID": id.uuidString.lowercased(), "planID": id.uuidString.lowercased()]
    if let receipt = status.receipt { value["receipt"] = try jsonObject(receipt) }
    return value
  }

  func operation(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["planID"])
    if input.fields["planID"] != nil {
      let id = try input.uuid("planID")
      if let product = try await productObservation(id) { return product }
      if let plan = try load(id) { return try await observationJSON(plan) }
      return try await observedReceipt(id)
    }
    let list = try session.knowledgeToolCheckpointIDs(contextID: contextID)
    return ["ok": true, "pendingPlans": list.ids.map { $0.uuidString.lowercased() }, "complete": list.complete]
  }

  func discard(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["planID"], required: ["planID"])
    let id = try input.uuid("planID")
    if let product = try await productDiscard(id) { return product }
    guard let plan = try load(id) else { return try await observedReceipt(id) }
    let state = try await primaryObservation(plan)
    guard ["prepared", "needsPreparation", "committed"].contains(state) else {
      throw WikiError.conflict("미확정 저장은 지울 수 없습니다. 같은 operation을 먼저 확인해 주세요.")
    }
    var value: [String: Any] = ["ok": true, "status": "discarded", "planID": id.uuidString.lowercased(), "sourceUndone": false]
    if let bytes = plan.profileEdit {
      let status = try await observation(WikiPreparedEdit(checkpoint: bytes))
      guard status != "uncertain" && status != "applied" else { throw WikiError.conflict("관계 정의 저장 결과부터 확인해 주세요.") }
      value["profileStatus"] = status
    }
    try session.storeKnowledgeToolCheckpoint(nil, id: id, contextID: contextID)
    return value
  }
}

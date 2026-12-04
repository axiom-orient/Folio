import Foundation
import FolioKnowledge
import FolioKnowledgeApple

private struct ProductPlan: Codable {
  let version: Int
  let productAction: String
  let id: UUID
  let workspaceID: UUID
  let command: String
  let inputJSON: String
  var recordID: String?
  var path: String?
  var expectedRevision: String?
  var edit: Data?
  var fileOperation: WikiFileOperation?
  var fileID: String?
  var inputRevision: String?
  var attachment: WikiAttachmentImport?
  var preparing = false
  var submitted = false
  var copySubmitted = false
}

extension FolioKnowledgeTools {
  func ensureCommandResources() throws {
    try requireContext()
    try commandResources.configure(directory: session.commandResourcesDirectory(contextID: contextID))
  }
  private func productLoad(_ id: UUID) throws -> ProductPlan? {
    try requireContext()
    guard let bytes = try session.knowledgeToolCheckpoint(id, contextID: contextID),
      let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
      object["productAction"] != nil else { return nil }
    let plan = try JSONDecoder().decode(ProductPlan.self, from: bytes)
    guard plan.version == 1, plan.id == id, plan.workspaceID == workspaceID else { throw FolioError.recoveryDamaged }
    return plan
  }
  private func productSave(_ plan: ProductPlan) throws {
    try requireContext()
    try session.storeKnowledgeToolCheckpoint(JSONEncoder().encode(plan), id: plan.id, contextID: contextID)
    activePlanID = plan.id
  }
  private func productRemove(_ id: UUID) throws { try session.storeKnowledgeToolCheckpoint(nil, id: id, contextID: contextID) }
  private func rejectDraft(_ id: String? = nil) throws {
    guard !session.recoverableDrafts.contains(where: { id == nil || $0.id == id }) else {
      throw WikiError.conflict("수동 편집 초안을 먼저 보존하고 정리해 주세요.")
    }
  }

  func productCall(_ name: String, _ json: String) async throws -> [String: Any]? {
    guard FolioProductToolSchema.all.contains(where: { $0.name == name }) else { return nil }
    try ensureCommandResources()
    switch name {
    case "folio_workspace":
      _ = try KnowledgeToolInput(json, allowed: [])
      let snapshot = try await session.currentWorkspace()
      return ["ok": true, "workspaceState": "ready", "workspaceID": snapshot.workspace.id.uuidString.lowercased(),
        "name": snapshot.workspace.name, "documentCount": snapshot.documents.count,
        "diagnostics": snapshot.diagnostics.map { $0.path + ": " + $0.reason }]
    case "folio_workspace_create", "folio_workspace_import": throw WikiError.conflict("연결된 자료함은 덮어쓰지 않습니다. 호스트에서 비어 있는 새 목적지를 선택해 주세요.")
    case "folio_documents":
      let input = try KnowledgeToolInput(json, allowed: ["cursor"])
      let snapshot = try await session.currentWorkspace()
      let rows = snapshot.documents.sorted { $0.id < $1.id }.map {
        ["documentID": $0.id, "title": $0.title, "path": $0.relativePath, "revision": $0.revision] as [String: Any]
      }
      return try productPage(rows, cursor: input.string("cursor"), fingerprint: snapshot.revision, kind: "documents")
    case "folio_document_read":
      let input = try KnowledgeToolInput(json, allowed: ["documentID"], required: ["documentID"])
      let value = try await session.sourceDocument(id: input.string("documentID", maximum: 512, required: true)!)
      return ["ok": true, "documentID": value.document.id, "path": value.document.relativePath,
        "revision": value.document.revision, "text": value.text, "derived": value.derived,
        "origin": value.derived ? "storedDerivedRecord" : "currentDocument", "verifiedQuotation": false]
    case "folio_library":
      let input = try KnowledgeToolInput(json, allowed: ["area", "cursor"])
      let area = try input.string("area", maximum: 16) ?? "notes"
      let rows: [[String: Any]]
      if area == "notes" {
        rows = try await session.libraryEntries().sorted { $0.relativePath < $1.relativePath }.map {
          ["path": $0.relativePath, "isDirectory": $0.isDirectory, "revision": $0.revision]
        }
      } else if area == "trash" {
        rows = try await session.trashEntries().sorted { $0.id.uuidString < $1.id.uuidString }.map {
          ["trashID": $0.id.uuidString.lowercased(), "originalPath": $0.originalPath, "revision": $0.revision,
            "isDirectory": $0.isDirectory, "available": $0.isAvailable, "diagnostic": $0.diagnostic as Any? ?? NSNull()]
        }
      } else { throw WikiError.invalidSource("notes 또는 trash를 선택해 주세요.") }
      let bytes = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
      return try productPage(rows, cursor: input.string("cursor"), fingerprint: SourceDigest.sha256(bytes), kind: area)
    case "folio_source_prepare", "folio_file_prepare", "folio_import_prepare":
      return try await productPrepare(name, json, old: nil)
    case "folio_input": return try commandResources.inputCommand(json)
    case "folio_export": return try await productExport(json)
    case "folio_artifact_read":
      let input = try KnowledgeToolInput(json, allowed: ["artifactID", "offset", "length"], required: ["artifactID"])
      func integer(_ key: String, fallback: Int) throws -> Int {
        guard let value = input.fields[key] else { return fallback }
        guard case .number(let raw) = value, let integer = Int(raw) else { throw WikiError.invalidSource("파일 읽기 범위를 확인해 주세요.") }
        return integer
      }
      return try commandResources.readArtifact(id: input.string("artifactID", maximum: 36, required: true)!,
        offset: integer("offset", fallback: 0), length: integer("length", fallback: 65_536))
    default: return nil
    }
  }

  private func productPage(_ rows: [[String: Any]], cursor: String?, fingerprint: String, kind: String) throws -> [String: Any] {
    struct Cursor: Codable { let scope: UUID; let kind: String; let fingerprint: String; let offset: Int }
    var offset = 0
    if let cursor {
      guard let bytes = Data(base64Encoded: cursor), bytes.count <= 1024 else { throw WikiError.invalidSource("목록 페이지를 다시 열어 주세요.") }
      guard let parsed = try? JSONDecoder().decode(Cursor.self, from: bytes) else { throw WikiError.invalidSource("목록 페이지를 다시 열어 주세요.") }
      guard parsed.scope == workspaceID, parsed.kind == kind, parsed.fingerprint == fingerprint,
        parsed.offset >= 0, parsed.offset <= rows.count else { throw FolioError.changedSource }
      offset = parsed.offset
    }
    let end = min(rows.count, offset + 20)
    let next: String? = end < rows.count ? try JSONEncoder().encode(Cursor(scope: workspaceID, kind: kind, fingerprint: fingerprint, offset: end)).base64EncodedString() : nil
    return ["ok": true, "items": Array(rows[offset..<end]), "nextCursor": next as Any? ?? NSNull(), "complete": next == nil]
  }

  private func productPrepare(_ command: String, _ json: String, old: ProductPlan?) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["action", "documentID", "expectedRevision", "path", "text", "title", "tags",
      "name", "domain", "aliases", "evidence", "assertion", "reviewID", "replacementIDs", "to", "trashID", "fileID"],
      maximumBytes: 512 * 1024)
    let id = UUID()
    var plan = ProductPlan(version: 1, productAction: "", id: id, workspaceID: workspaceID, command: command, inputJSON: json)
    if command == "folio_file_prepare" {
      try rejectDraft()
      let action = try input.string("action", maximum: 32, required: true)!
      let operation: WikiFileOperation
      let allowed: Set<String>
      switch action {
      case "createFolder":
        allowed = ["action", "path"]; operation = .createFolder(path: try input.string("path", maximum: 512, required: true)!)
      case "move":
        allowed = ["action", "path", "to", "expectedRevision"]
        operation = .move(path: try input.string("path", maximum: 512, required: true)!, to: try input.string("to", maximum: 512, required: true)!)
      case "trash":
        allowed = ["action", "path", "expectedRevision"]; operation = .trash(path: try input.string("path", maximum: 512, required: true)!)
      case "restore", "purge":
        allowed = ["action", "trashID", "expectedRevision"]
        let trashID = try input.uuid("trashID"); operation = action == "restore" ? .restore(id: trashID) : .purge(id: trashID)
      default: throw WikiError.invalidSource("지원하지 않는 파일 작업입니다.")
      }
      _ = try KnowledgeToolInput(json, allowed: allowed, required: ["action"])
      let revision = try input.string("expectedRevision", maximum: 64, required: action != "createFolder")
      try await validateFilePreparation(operation, expectedRevision: revision)
      plan = ProductPlan(version: 1, productAction: "file", id: id, workspaceID: workspaceID, command: command,
        inputJSON: json, expectedRevision: revision, fileOperation: operation)
      try productSave(plan)
      return productPreview(plan)
    }
    if command == "folio_import_prepare" {
      _ = try KnowledgeToolInput(json, allowed: ["fileID"], required: ["fileID"])
      let fileID = try input.string("fileID", maximum: 36, required: true)!
      let url = try commandResources.inputURL(id: fileID)
      let metadata = try commandResources.inputDescriptor(id: fileID)
      let markdown = ["md", "markdown"].contains(url.pathExtension.lowercased())
      if markdown {
        guard (metadata["size"] as? Int ?? Int.max) <= 256 * 1024 else { throw WikiError.invalidSource("Markdown은 256 KiB 이하만 가져올 수 있습니다.") }
        if try !commandResources.inputIsHostSelected(id: fileID) { try rejectDerivedSource(Data(contentsOf: url)) }
      }
      guard markdown || (metadata["size"] as? Int ?? Int.max) <= 50 * 1024 * 1024 else { throw WikiError.invalidSource("첨부 파일은 50 MiB 이하만 사용할 수 있습니다.") }
      let recordID = old?.recordID ?? id.uuidString.lowercased()
      let path = old?.path ?? "notes/" + id.uuidString.lowercased() + "-" + url.lastPathComponent
      plan = ProductPlan(version: 1, productAction: markdown ? "markdownImport" : "attachment", id: id, workspaceID: workspaceID,
        command: command, inputJSON: json, recordID: recordID, path: markdown ? path : "notes/" + id.uuidString.lowercased() + ".md",
        fileID: fileID, inputRevision: metadata["revision"] as? String)
      if markdown {
        let edit = try await session.prepareMarkdownImport(fromSelectedURL: url, operationID: id, destinationPath: path, recordID: recordID)
        try storeProductEdit(edit, in: &plan)
      } else { try productSave(plan) }
      return productPreview(plan)
    }
    let action = try input.string("action", maximum: 32, required: true)!
    let allowed: Set<String>
    switch action {
    case "create": allowed = ["action", "path", "text"]
    case "edit": allowed = ["action", "documentID", "expectedRevision", "text"]
    case "metadata": allowed = ["action", "documentID", "expectedRevision", "title", "tags"]
    case "sourcedConcept": allowed = ["action", "name", "domain", "aliases", "evidence"]
    case "sourcedAssertion": allowed = ["action", "assertion", "evidence"]
    case "ocrMigration": allowed = ["action", "reviewID", "replacementIDs"]
    default: throw WikiError.invalidSource("지원하지 않는 원문 준비입니다.")
    }
    _ = try KnowledgeToolInput(json, allowed: allowed, required: ["action"], maximumBytes: 512 * 1024)
    plan = ProductPlan(version: 1, productAction: action, id: id, workspaceID: workspaceID, command: command,
      inputJSON: json, recordID: old?.recordID ?? id.uuidString.lowercased())
    let edit: WikiPreparedEdit
    if action == "create" {
      let path = try old?.path ?? input.string("path", maximum: 512) ?? "notes/" + plan.recordID! + ".md"
      let text = try input.string("text", maximum: 256 * 1024, required: true)!
      try rejectDerivedSource(Data(text.utf8))
      let bytes = try WikiMarkdownEditor.addingStableID(bytes: Data(text.utf8), id: plan.recordID!)
      plan.path = path
      edit = try await session.prepareSourceEdit(path: path, expectedRevision: nil, text: String(decoding: bytes, as: UTF8.self), operationID: id)
    } else if action == "edit" || action == "metadata" {
      let documentID = try input.string("documentID", maximum: 512, required: true)!
      try rejectDraft(documentID)
      let source = try await session.sourceDocument(id: documentID)
      guard !source.derived else { throw WikiError.invalidSource("지식 기록은 전용 수정·철회 명령을 사용해 주세요.") }
      let revision = try input.string("expectedRevision", maximum: 64, required: true)!
      guard source.document.revision == revision else { throw FolioError.changedSource }
      plan.recordID = documentID; plan.path = source.document.relativePath; plan.expectedRevision = revision
      if action == "metadata" {
        edit = try await session.prepareDocumentMetadata(path: source.document.relativePath, expectedRevision: revision,
          title: input.string("title", maximum: 512, required: true)!, tags: input.strings("tags", maximumCount: 64, maximumBytes: 512) ?? source.document.tags, operationID: id)
      } else {
        let text = try input.string("text", maximum: 256 * 1024, required: true)!
        try rejectDerivedSource(Data(text.utf8))
        edit = try await session.prepareSourceEdit(path: source.document.relativePath, expectedRevision: revision, text: text, operationID: id)
      }
    } else if action == "ocrMigration" {
      let review = try await commandResources.resolveOCRReview(input.string("reviewID", maximum: 36, required: true)!, session: session)
      let selected = try input.strings("replacementIDs", maximumCount: 8, maximumBytes: 512) ?? []
      guard !selected.isEmpty, Set(selected).count == selected.count,
        selected.allSatisfy({ id in review.candidates.contains { $0.id == id } }) else { throw WikiError.invalidSource("대조한 새 인용을 1–8개 선택해 주세요.") }
      plan.recordID = review.recordID; plan.path = "notes/" + review.recordID + ".md"
      plan.preparing = true; try productSave(plan)
      edit = try await session.prepareOCRCitationMigration(review, replacementIDs: selected, operationID: id)
    } else {
      let selected = try sourceEvidence(input)
      plan.path = "notes/" + plan.recordID! + ".md"
      if action == "sourcedConcept" {
        let concept = WikiKnowledgeConcept(id: plan.recordID!, domain: try input.string("domain", maximum: 256) ?? "",
          labels: [.init(language: "und", preferred: try input.string("name", maximum: 512, required: true)!,
            aliases: try input.strings("aliases", maximumCount: 64, maximumBytes: 512) ?? [])],
          mentions: selected.map { .init(evidence: $0.evidence) })
        plan.preparing = true; try productSave(plan)
        edit = try await session.prepareKnowledgeConcept(concept, operationID: id)
      } else {
        guard var fields = input.fields["assertion"]?.objectValue,
          Set(fields.keys).isDisjoint(with: ["recordID", "state", "evidence"]) else { throw WikiError.invalidSource("원문 주장과 호스트 필드를 구분해 주세요.") }
        fields["recordID"] = .string(plan.recordID!); fields["state"] = .string("accepted")
        fields["evidence"] = try WikiJSONValue.parse(JSONEncoder().encode(selected))
        let aliases = try sourceEvidenceAliases(input)
        func text(_ value: WikiJSONValue) throws -> WikiJSONValue {
          guard var object = value.objectValue, let citations = object["citations"]?.arrayValue else { return value }
          object["citations"] = .array(try citations.map { item in
            guard var citation = item.objectValue, let handle = citation["evidenceID"]?.stringValue,
              let evidence = aliases[handle] else { throw WikiError.invalidSource("선택한 근거 handle로 인용해 주세요.") }
            citation["evidenceID"] = .string(evidence.id); return .object(citation)
          })
          return .object(object)
        }
        for key in ["statement", "value", "unit", "edition"] { if let value = fields[key] { fields[key] = try text(value) } }
        if let conditions = fields["conditions"]?.arrayValue { fields["conditions"] = .array(try conditions.map(text)) }
        let assertion = try WikiKnowledgeAssertion.decodeInput(WikiJSONValue.object(fields).encoded())
        plan.preparing = true; try productSave(plan)
        edit = try await session.prepareKnowledgeAssertion(assertion, operationID: id)
      }
    }
    try storeProductEdit(edit, in: &plan)
    return productPreview(plan)
  }

  private func sourceEvidenceAliases(_ input: KnowledgeToolInput) throws -> [String: WikiKnowledgeEvidence] {
    guard let values = input.fields["evidence"]?.arrayValue, !values.isEmpty, values.count <= 64 else { throw WikiError.invalidSource("원문 근거를 선택해 주세요.") }
    var result: [String: WikiKnowledgeEvidence] = [:]
    for value in values {
      guard let object = value.objectValue, Set(object.keys).isSubset(of: ["handle", "role"]), let handle = object["handle"]?.stringValue else { throw WikiError.invalidSource("근거 handle을 확인해 주세요.") }
      result[handle] = try commandResources.resolveEvidence(handle)
    }
    return result
  }
  private func sourceEvidence(_ input: KnowledgeToolInput) throws -> [WikiKnowledgeAssertionEvidence] {
    let aliases = try sourceEvidenceAliases(input)
    return try input.fields["evidence"]!.arrayValue!.map { value in
      let object = value.objectValue!, handle = object["handle"]!.stringValue!
      let rawRole: String
      if let value = object["role"] {
        guard let text = value.stringValue else { throw WikiError.invalidSource("원문 근거 역할을 확인해 주세요.") }
        rawRole = text
      } else { rawRole = "support" }
      guard let role = WikiKnowledgeAssertionEvidence.Role(rawValue: rawRole), let evidence = aliases[handle] else { throw WikiError.invalidSource("원문 근거 역할을 확인해 주세요.") }
      return .init(evidence: evidence, role: role)
    }
  }
  private func rejectDerivedSource(_ bytes: Data) throws {
    guard try !WikiMarkdownParser.isDerivedKnowledgeNote(bytes: bytes), try WikiOntologyRecord.read(bytes: bytes) == nil else {
      throw WikiError.invalidSource("원문 명령으로 지식 기록을 만들거나 덮어쓸 수 없습니다.")
    }
  }
  private func storeProductEdit(_ edit: WikiPreparedEdit, in plan: inout ProductPlan) throws {
    plan.edit = try JSONEncoder().encode(edit); plan.path = edit.relativePath; plan.preparing = false
    if let document = try? WikiMarkdownParser.document(relativePath: edit.relativePath, bytes: edit.replacementBytes) { plan.recordID = document.id }
    try productSave(plan)
  }
  private func productPreview(_ plan: ProductPlan) -> [String: Any] {
    var value: [String: Any] = ["ok": true, "status": "prepared", "planID": plan.id.uuidString.lowercased(),
      "operationID": plan.id.uuidString.lowercased(), "action": plan.productAction, "sourceChanged": false]
    if let path = plan.path { value["path"] = path }
    if let revision = plan.expectedRevision { value["expectedRevision"] = revision }
    if let id = plan.recordID { value["documentID"] = id }
    if let bytes = plan.edit, let edit = try? WikiPreparedEdit(checkpoint: bytes) {
      value["preview"] = ["after": edit.after]
      value["resultRevision"] = edit.resultRevision
    }
    if let file = plan.fileOperation { value["fileOperation"] = try? jsonObject(file) }
    if let fileID = plan.fileID { value["inputFile"] = try? commandResources.inputDescriptor(id: fileID) }
    if plan.attachment != nil { value["attachmentStatus"] = "copied"; value["remainingEffects"] = ["noteCommitOrImportReceipt"] }
    return value
  }

  private func validateFilePreparation(_ operation: WikiFileOperation, expectedRevision: String?) async throws {
    _ = try await session.previewFileOperation(operation, expectedRevision: expectedRevision, operationID: UUID())
  }

  func productExecute(_ id: UUID) async throws -> [String: Any]? {
    try ensureCommandResources()
    guard var plan = try productLoad(id) else { return try await productObservation(id) }
    activePlanID = id
    try rejectDraft(plan.fileOperation == nil ? plan.recordID : nil)
    if let operation = plan.fileOperation {
      if plan.submitted { return try await productObservationValue(plan) }
      plan.submitted = true; try productSave(plan)
      do { _ = try await session.performFileOperation(operation, expectedRevision: plan.expectedRevision, operationID: id) }
      catch is CancellationError { throw CancellationError() }
      catch { return try await productObservationValue(plan) }
      return try await productObservationValue(plan)
    }
    if plan.productAction == "attachment" {
      if plan.submitted {
        let state = try await productEditState(plan)
        if state.0 == "committed", let receipt = state.1 {
          let copied = try await session.observedAttachmentImport(id)
          guard let copied else { return try await productObservationValue(plan) }
          try await session.finishAttachmentImport(copied, receipt: receipt)
        }
        return try await productObservationValue(plan)
      }
      if plan.preparing { return try await productObservationValue(plan) }
      let copied: WikiAttachmentImport
      if let observed = try await session.observedAttachmentImport(id) { copied = observed }
      else {
        if try await session.hasAttachmentImportIntent(id) || plan.copySubmitted { return try await productObservationValue(plan) }
        guard let fileID = plan.fileID else { throw FolioError.recoveryDamaged }
        plan.copySubmitted = true; try productSave(plan)
        do { copied = try await session.importAttachment(fromSelectedURL: commandResources.inputURL(id: fileID), operationID: id) }
        catch is CancellationError { throw CancellationError() }
        catch { return try await productObservationValue(plan) }
      }
      guard copied.sourceRevision == plan.inputRevision else { throw FolioError.changedSource }
      plan.attachment = copied; plan.path = copied.notePath; plan.recordID = copied.noteID
      plan.preparing = true; try productSave(plan)
      do { try storeProductEdit(try await session.prepareAttachmentNote(copied), in: &plan) }
      catch is CancellationError { throw CancellationError() }
      catch { return try await productObservationValue(plan) }
    }
    if plan.submitted || plan.preparing { return try await productObservationValue(plan) }
    guard let bytes = plan.edit else { return try await productObservationValue(plan) }
    let edit = try WikiPreparedEdit(checkpoint: bytes)
    plan.submitted = true; try productSave(plan)
    do {
      let receipt: WikiWriteReceipt
      switch plan.productAction {
      case "sourcedConcept": receipt = try await session.executeKnowledgeConcept(edit)
      case "sourcedAssertion": receipt = try await session.executeKnowledgeAssertion(edit)
      case "ocrMigration": receipt = try await session.executeOCRCitationMigration(edit)
      default: receipt = try await session.executeSourceEdit(edit)
      }
      if let attachment = plan.attachment { try await session.finishAttachmentImport(attachment, receipt: receipt) }
    } catch is CancellationError { throw CancellationError() }
    catch { return try await productObservationValue(plan) }
    return try await productObservationValue(plan)
  }

  private func productEditState(_ plan: ProductPlan) async throws -> (String, WikiWriteReceipt?) {
    let observed = try await session.sourceOperationStatus(plan.id)
    if let bytes = plan.edit {
      let edit = try WikiPreparedEdit(checkpoint: bytes)
      if let receipt = observed.receipt {
        guard receipt.operationID == plan.id, receipt.relativePath == edit.relativePath,
          receipt.sourceRevision == edit.resultRevision, receipt.previousRevision == edit.expectedRevision else { throw FolioError.recoveryDamaged }
        return ("committed", receipt)
      }
      let revision = try await session.knowledgeToolSourceRevision(path: edit.relativePath, contextID: contextID)
      if revision == edit.resultRevision { return ("applied", nil) }
      if observed.state == .notObserved, revision == edit.expectedRevision {
        return (plan.submitted ? "needsPreparation" : "prepared", nil)
      }
      return ("uncertain", nil)
    }
    if observed.state != .notObserved { return (observed.state == .committed ? "uncertain" : observed.state.rawValue, nil) }
    guard let path = plan.path,
      try await session.knowledgeToolSourceRevision(path: path, contextID: contextID) == plan.expectedRevision else { return ("uncertain", nil) }
    return (plan.preparing || plan.submitted ? "needsPreparation" : "prepared", nil)
  }

  func productObservation(_ id: UUID) async throws -> [String: Any]? {
    try ensureCommandResources()
    if let plan = try productLoad(id) { return try await productObservationValue(plan) }
    let file = try await session.fileOperationReceipt(operationID: id)
    guard file.state != .notObserved else { return nil }
    var value: [String: Any] = ["ok": true, "status": file.state.rawValue, "planID": id.uuidString.lowercased(), "operationID": id.uuidString.lowercased()]
    if let change = file.change { value["receipt"] = try jsonObject(change) }
    return value
  }

  private func productObservationValue(_ plan: ProductPlan) async throws -> [String: Any] {
    var value: [String: Any] = ["ok": true, "planID": plan.id.uuidString.lowercased(), "operationID": plan.id.uuidString.lowercased(), "action": plan.productAction]
    if let path = plan.path { value["path"] = path }
    if let recordID = plan.recordID { value["documentID"] = recordID }
    if let operation = plan.fileOperation {
      let state = try await session.fileOperationStatus(operation, expectedRevision: plan.expectedRevision, operationID: plan.id)
      value["status"] = state.state == .notObserved ? (plan.submitted ? "needsPreparation" : "prepared") : state.state.rawValue
      if let change = state.change { value["receipt"] = try jsonObject(change); try productRemove(plan.id) }
      if state.state == .uncertain { value["next"] = "folio_operation" }
      return value
    }
    let state = try await productEditState(plan)
    value["status"] = state.0
    if let receipt = state.1 { value["receipt"] = try jsonObject(receipt) }
    var complete = true
    if plan.productAction == "attachment" {
      do {
        if let copied = try await session.observedAttachmentImport(plan.id) {
          value["attachmentStatus"] = "copied"
          value["attachmentRevision"] = copied.sourceRevision
          complete = copied.linkedReceipt != nil
          if !complete { value["remainingEffects"] = ["noteCommitOrImportReceipt"] }
        } else if plan.copySubmitted {
          value["attachmentStatus"] = try await session.hasAttachmentImportIntent(plan.id) ? "uncertain" : "notObserved"
          value["status"] = value["attachmentStatus"] as? String == "uncertain" ? "uncertain" : "needsPreparation"
          complete = false
        }
      } catch let error as FolioError { throw error }
      catch { value["attachmentStatus"] = "uncertain"; value["status"] = state.0 == "committed" ? "committed" : "uncertain"; complete = false }
    }
    if state.0 == "committed" && complete { try productRemove(plan.id) }
    if ["uncertain", "applied"].contains(value["status"] as? String ?? "") { value["next"] = "folio_operation" }
    return value
  }

  func productRetry(_ id: UUID) async throws -> [String: Any]? {
    try ensureCommandResources()
    guard var plan = try productLoad(id) else { return nil }
    let value = try await productObservationValue(plan)
    guard value["status"] as? String == "needsPreparation" else { throw WikiError.conflict("쓰기가 미관측인 준비만 다시 준비할 수 있습니다.") }
    if plan.productAction == "attachment" {
      plan.edit = nil; plan.preparing = false; plan.submitted = false
      if let copied = try await session.observedAttachmentImport(id) {
        plan.attachment = copied
      } else {
        guard !(try await session.hasAttachmentImportIntent(id)) else { throw WikiError.conflict("첨부 복사 결과를 먼저 확인해 주세요.") }
        plan.copySubmitted = false
      }
      try productSave(plan)
      return productPreview(plan)
    }
    let next = try await productPrepare(plan.command, plan.inputJSON, old: plan)
    try productRemove(id)
    return next
  }

  func productDiscard(_ id: UUID) async throws -> [String: Any]? {
    try ensureCommandResources()
    guard let plan = try productLoad(id) else { return nil }
    let value = try await productObservationValue(plan)
    guard ["prepared", "needsPreparation", "committed"].contains(value["status"] as? String ?? "") else { throw WikiError.conflict("미확정 효과는 지울 수 없습니다. 같은 operation을 확인해 주세요.") }
    if value["attachmentStatus"] as? String == "uncertain" { throw WikiError.conflict("첨부 복사 결과를 먼저 확인해 주세요.") }
    try productRemove(id)
    var result: [String: Any] = ["ok": true, "status": "discarded", "planID": id.uuidString.lowercased(), "sourceUndone": false]
    if let status = value["attachmentStatus"] { result["attachmentStatus"] = status }
    return result
  }

  private func productExport(_ json: String) async throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["kind", "documentID", "expectedRevision"], required: ["kind"])
    let kind = try input.string("kind", maximum: 32, required: true)!
    let documentID = try input.string("documentID", maximum: 512, required: kind == "markdown")
    let url: URL, mimeType: String
    var stagingDirectory: URL?
    defer { if let stagingDirectory { try? FileManager.default.removeItem(at: stagingDirectory) } }
    var complete = true
    var diagnostics: [String] = []
    var omittedEvidenceIDs: [String] = []
    if kind == "markdown" {
      let source = try await session.sourceDocument(id: documentID!)
      let expected = try input.string("expectedRevision", maximum: 64, required: true)!
      guard source.document.revision == expected else { throw FolioError.changedSource }
      url = try await session.exportMarkdown(path: source.document.relativePath, expectedRevision: expected); mimeType = "text/markdown"
      stagingDirectory = url.deletingLastPathComponent()
    } else {
      guard input.fields["expectedRevision"] == nil else { throw WikiError.invalidSource("지식·ZIP 내보내기에는 문서 revision을 지정하지 마세요.") }
      if kind == "sourceZIP" {
        guard documentID == nil else { throw WikiError.invalidSource("원문 ZIP은 전체 자료함을 내보냅니다.") }
        url = try await session.exportSourceArchive(); mimeType = "application/zip"
        stagingDirectory = url.deletingLastPathComponent()
      }
      else if kind == "knowledgeJSONLD" {
        let export = try await session.exportKnowledgeGraphJSONLD(documentID: documentID)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FolioJSONLD-" + UUID().uuidString)
        try WikiLocalStorage.createDirectory(folder)
        stagingDirectory = folder
        url = folder.appendingPathComponent("knowledge.jsonld"); try export.data.write(to: url); mimeType = "application/ld+json"; complete = export.complete
        diagnostics = export.diagnostics; omittedEvidenceIDs = export.omittedEvidenceIDs
      } else { throw WikiError.invalidSource("지원하지 않는 내보내기 종류입니다.") }
    }
    try requireContext()
    let artifact = try commandResources.registerArtifact(url, mimeType: mimeType)
    return ["ok": true, "artifact": artifact, "complete": complete, "diagnostics": diagnostics,
      "omittedEvidenceIDs": omittedEvidenceIDs, "atomicSnapshot": false, "selectedDocumentID": documentID as Any? ?? NSNull()]
  }
}

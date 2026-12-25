import FolioOntology
import Foundation
import FolioKnowledge
import FolioKnowledgeApple

/// Only a pending knowledge-note submission is retained. A retry observes that
/// exact writer operation instead of creating another note.
@MainActor final class FolioKnowledgeSaves {
  struct Key: Hashable {
    let root: URL
    let workspaceID: UUID
    let recoveryScope: URL
    let question: String
    let evidence: [WikiKnowledgeEvidence]
  }
  var submissions: [Key: FolioSubmittedDocument] = [:]
  var working: Set<Key> = []
}

extension WikiAppModel {
  /// Every search entry captures the same window and admitted workspace context.
  func openKnowledgeSearch(in window: WikiWindowState, documentID: String? = nil, question: String = "") {
    guard hasOpenWorkspace, let context = documentContext else { return }
    window.knowledgeRequest = .init(documentID: documentID, initialQuestion: question,
      context: context, workspaceGeneration: workspaceGeneration)
  }

  /// Saving is an explicit source write. Search itself never writes a note.
  @discardableResult public func saveKnowledgeAnswer(_ answer: WikiKnowledgeAnswer, in window: WikiWindowState) async -> Bool {
    guard hasOpenWorkspace, let workspace, let recoveryScope = draftStore.recoveryScopeURL else {
      message = "자료함을 다시 열어 주세요."
      return false
    }
    guard !isBusy, !answer.evidence.isEmpty else {
      message = "저장할 근거와 현재 작업 상태를 확인해 주세요."
      return false
    }
    let generation = workspaceGeneration
    let key = FolioKnowledgeSaves.Key(root: workspace.root, workspaceID: workspace.workspaceID,
      recoveryScope: recoveryScope, question: answer.question, evidence: answer.evidence)
    guard knowledgeSaves.working.insert(key).inserted else {
      message = "같은 근거 노트를 저장하고 있습니다."
      return false
    }
    defer { knowledgeSaves.working.remove(key) }
    message = nil

    // An earlier write may already have succeeded even if its source has since
    // changed. Observe that saved historical note before rechecking a new write.
    if let pending = knowledgeSaves.submissions[key] {
      switch await pending.observe(in: workspace) {
      case .committed:
        guard generation == workspaceGeneration, hasOpenWorkspace else { return false }
        let opened = await openCreatedDocument(pending.confirmed(), in: window, editing: false)
        if opened { knowledgeSaves.submissions.removeValue(forKey: key); message = nil }
        return opened
      case .notObserved:
        knowledgeSaves.submissions.removeValue(forKey: key)
        if generation == workspaceGeneration { message = "이전 저장이 반영되지 않았습니다. ‘노트로 저장’을 눌러 다시 저장하세요." }
        return false
      case .uncertain(let diagnostic):
        if generation == workspaceGeneration { message = "저장 결과를 확인하고 있습니다. 같은 노트를 다시 만들지 않았습니다. " + diagnostic }
        return false
      }
    }

    let checkStartedAt = Date()
    do {
      try Task.checkCancellation()
      _ = try await workspace.readKnowledgeEvidence(answer.evidence)
      guard generation == workspaceGeneration, hasOpenWorkspace else { return false }
      let content = try FolioKnowledgeNote.content(answer, sourceCheckStartedAt: checkStartedAt, sourceCheckFinishedAt: Date())
      try Task.checkCancellation()
      guard generation == workspaceGeneration, hasOpenWorkspace else { return false }
      let created = await createDocument(in: window, title: content.title, body: content.body,
        additionalFrontmatter: content.frontmatter, knowledgeEvidence: answer.evidence)
      guard let created else { return false }
      // Keep the submitted identity even if switching workspaces prevented
      // presentation. The creator only returns a confirmed or uncertain write.
      knowledgeSaves.submissions[key] = created
      guard generation == workspaceGeneration, hasOpenWorkspace, created.wasObserved else { return false }
      if window.selectedDocumentID == created.id, drafts[created.id] != nil {
        knowledgeSaves.submissions.removeValue(forKey: key)
        message = nil
        return true
      }
      return false
    } catch {
      guard generation == workspaceGeneration else { return false }
      if (error as? WikiError) == .changedSource {
        message = "원문이 바뀌었습니다. 근거를 다시 찾은 뒤 저장해 주세요."
      } else { message = "근거를 저장하지 못했습니다. " + error.localizedDescription }
      return false
    }
  }
}

/// IDs and byte/page provenance remain in frontmatter. The body contains the
/// question, literal quotations and usable source links, without truth claims.
enum FolioKnowledgeNote {
  struct Content { let title: String; let body: String; let frontmatter: String }
  private struct Provenance: Encodable {
    let version = 1
    let question: String
    let checkedAt: Date
    let sourceCheckStartedAt: Date
    let sourceCheckFinishedAt: Date
    let atomicSnapshot: Bool
    let evidence: [Item]
    struct Item: Encodable {
      let evidence: WikiKnowledgeEvidence
      let producer: String?
    }
  }

  static func content(_ answer: WikiKnowledgeAnswer, sourceCheckStartedAt: Date, sourceCheckFinishedAt: Date) throws -> Content {
    guard !answer.evidence.isEmpty else { throw WikiError.invalidSource("저장할 근거가 없습니다.") }
    let provenance = Provenance(question: answer.question, checkedAt: answer.checkedAt,
      sourceCheckStartedAt: sourceCheckStartedAt, sourceCheckFinishedAt: sourceCheckFinishedAt,
      atomicSnapshot: answer.atomicSnapshot, evidence: answer.evidence.map {
        Provenance.Item(evidence: $0, producer: $0.pdfRegion?.producer ?? ($0.source.kind == .pdf ? WikiPDFExtractor.identifier : nil))
      })
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys; encoder.dateEncodingStrategy = .iso8601
    let scalar = try WikiMarkdownEditor.jsonMetadataScalar(encoder.encode(provenance))
    let frontmatter = "folio_knowledge_note: true\nfolio_knowledge_provenance: " + scalar + "\n"
    let placeholderID = "00000000-0000-0000-0000-000000000000"
    guard ("---\nid: " + placeholderID + "\n" + frontmatter + "---\n").utf8.count <= 65_536 else {
      throw WikiError.invalidSource("근거의 출처 정보가 저장 가능한 크기를 넘습니다. 근거 수를 줄여 저장해 주세요.")
    }
    let question = answer.question.components(separatedBy: .newlines).joined(separator: " ")
    var title = "근거 · "
    for character in question {
      if title.utf8.count + String(character).utf8.count > 480 { break }
      title.append(character)
    }
    var parts: [String] = []
    if !title.utf8.elementsEqual(("근거 · " + answer.question).utf8) {
      parts.append("## 검색 내용\n\n" + WikiMarkdownEditor.literalInline(answer.question))
    }
    for evidence in answer.evidence {
      parts.append(try evidence.savedCitationMarkdown(from: "notes/saved.md"))
    }
    let body = parts.joined(separator: "\n\n") + "\n"
    guard FolioInput.documentSource(id: placeholderID, title: title, body: body,
      additionalFrontmatter: frontmatter).utf8.count <= 256 * 1024 else {
      throw WikiError.invalidSource("근거 노트가 저장 가능한 크기를 넘습니다. 근거 수를 줄여 저장해 주세요.")
    }
    return Content(title: title, body: body, frontmatter: frontmatter)
  }
}

extension WikiAppModel {
  func knowledgeDraft(for key: String) throws -> FolioKnowledgeDraft? {
    try draftStore.knowledgeDraft(for: key)
  }
  func storeKnowledgeDraft(_ draft: FolioKnowledgeDraft, for key: String) throws {
    try draftStore.storeKnowledgeDraft(draft, for: key)
  }
  func removeKnowledgeDraft(for key: String) throws {
    try draftStore.removeKnowledgeDraft(for: key)
  }

  @discardableResult func retireKnowledgeRecord(_ reference: RecordReference,
    expectedRevision: String
  ) async -> Bool {
    let identity = "retire:" + reference.id + ":" + expectedRevision
    return await saveKnowledgeRecord(identity: identity, evidence: [], recoveryID: reference.kind.rawValue + ":" + reference.recordID,
      prepare: { workspace in
        let plan = try await workspace.prepareKnowledgeRetirement(reference, expectedRevision: expectedRevision, operationID: UUID())
        return .edit(id: reference.recordID, plan: plan)
      }, execute: { workspace, plan in
        switch reference.kind {
        case .concept: try await workspace.executeKnowledgeConcept(plan)
        case .assertion: try await workspace.executeKnowledgeAssertion(plan)
        }
      })
  }

  @discardableResult func savePersonalKnowledgeConcept(id: String, name: String, aliases: [String],
    domain: String, definition: String, nodeKind: ConceptKind, expectedRevision: String? = nil
  ) async -> Bool {
    let concept = WikiKnowledgeConcept(id: id, domain: domain,
      labels: [.init(language: "und", preferred: name.trimmingCharacters(in: .whitespacesAndNewlines),
        aliases: Array(Set(aliases)).filter { !$0.isEmpty && $0 != name }.sorted())], mentions: [],
      nodeKind: nodeKind,
      definition: definition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil
        : .init(text: definition, citations: [], origin: .unquoted),
      provenance: .init(origin: .userAuthored))
    do {
      let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
      let identity = "personal-concept:" + SourceDigest.sha256(try encoder.encode(concept)) + ":" + (expectedRevision ?? "")
      return await saveKnowledgeRecord(identity: identity, evidence: [], recoveryID: "concept:" + id,
        prepare: { workspace in
          let path: String?
          let value: WikiKnowledgeConcept
          if let expectedRevision {
            let current = try await workspace.readKnowledgeConcept(id: id)
            guard current.revision == expectedRevision, folioKnowledgeCanEditPersonalConcept(current.concept),
              current.concept.effectiveNodeKind == nodeKind else { throw WikiError.changedSource }
            path = current.relativePath
            value = .init(id: id, domain: concept.domain,
              labels: [.init(language: current.concept.labels.first?.language ?? "und",
                preferred: concept.labels[0].preferred, aliases: concept.labels[0].aliases)],
              mentions: [], state: current.concept.state, nodeKind: nodeKind, definition: concept.definition,
              provenance: current.concept.provenance)
          } else { path = nil; value = concept }
          let plan = try await workspace.prepareKnowledgeConcept(value, relativePath: path,
            expectedRevision: expectedRevision, operationID: UUID())
          return .edit(id: id, plan: plan)
        }, execute: { workspace, plan in try await workspace.executeKnowledgeConcept(plan) })
    } catch { message = error.localizedDescription; return false }
  }

  @discardableResult func savePersonalKnowledgeAssertion(id: String, statement: String, conceptIDs: [String],
    expectedRevision: String? = nil
  ) async -> Bool {
    let assertion = WikiKnowledgeAssertion(id: id,
      statement: .init(text: statement, citations: [], origin: .unquoted), conceptIDs: conceptIDs,
      evidence: [], form: .text, provenance: .init(origin: .userAuthored))
    do {
      let identity = "personal-thought:" + (try assertion.contentDigest()) + ":" + (expectedRevision ?? "")
      return await saveKnowledgeRecord(identity: identity, evidence: [], recoveryID: "assertion:" + id,
        prepare: { workspace in
          let path: String?
          let value: WikiKnowledgeAssertion
          if let expectedRevision {
            let current = try await workspace.readKnowledgeAssertion(id: id)
            guard current.revision == expectedRevision, current.assertion.form == .text,
              folioKnowledgeCanEditPersonalAssertion(current.assertion) else {
              throw WikiError.changedSource
            }
            path = current.relativePath
            value = retainingPersonalKnowledgeOrigin(assertion, from: current.assertion)
          } else { path = nil; value = assertion }
          let plan = try await workspace.prepareKnowledgeAssertion(value, relativePath: path,
            expectedRevision: expectedRevision, operationID: UUID())
          return .edit(id: id, plan: plan)
        }, execute: { workspace, plan in try await workspace.executeKnowledgeAssertion(plan) })
    } catch { message = error.localizedDescription; return false }
  }

  @discardableResult func saveKnowledgeBinaryRelation(id: String, subject: RecordReference,
    predicateID: String, object: RecordReference, expectedConceptRevisions: [String: String],
    schemaRevision: String?, predicateDefinition: PredicateDefinition? = nil,
    polarity: AssertionPolarity = .affirmed, conditions: [String] = [], evidence: [WikiKnowledgeEvidence] = [], expectedRevision: String? = nil
  ) async -> Bool {
    let generation = workspaceGeneration
    let recoveryScope = draftStore.recoveryScopeURL
    do {
      let references = Array(Set([subject, object]))
      guard Set(references.map(\.recordID)).count == references.count,
        Set(expectedConceptRevisions.keys).isSuperset(of: references.map(\.recordID)) else { throw WikiError.changedSource }
      let conceptIDs = references.filter { $0.kind == .concept }.map(\.recordID).sorted()
      let citations = evidence.map { WikiKnowledgeAssertionCitation(evidenceID: $0.id, quote: $0.text) }
      let label = predicateDefinition?.label ?? OntologyProfile.personal.predicate(id: predicateID)?.label ?? "관계"
      let assertion = WikiKnowledgeAssertion(id: id,
        statement: .init(text: label, citations: citations, origin: evidence.isEmpty ? .unquoted : .interpretation),
        polarity: polarity, conceptIDs: conceptIDs,
        conditions: conditions.map { .init(text: $0, citations: [], origin: .unquoted) },
        evidence: evidence.map { .init(evidence: $0) }, form: .binary(subject: subject, predicateID: predicateID, object: .node(object)),
        provenance: .init(origin: .userAuthored))
      let identity = "binary:" + (try assertion.contentDigest()) + ":" + (expectedRevision ?? "")
      return await saveKnowledgeRecord(identity: identity, evidence: evidence, recoveryID: "assertion:" + id,
        prepare: { workspace in
          var schema = try await workspace.readKnowledgeProfile()
          try self.requireKnowledgeSaveContext(generation: generation, recoveryScope: recoveryScope)
          let profileRecoveryID = "profile:" + id
          var reviewedSchemaRevision = schemaRevision
          if let pending = try self.draftStore.knowledgeSubmission(for: profileRecoveryID) {
            let observation = await pending.observe(in: workspace)
            try self.requireKnowledgeSaveContext(generation: generation, recoveryScope: recoveryScope)
            switch observation {
            case .committed:
              try self.draftStore.removeKnowledgeSubmission(for: profileRecoveryID)
              guard pending.requestIdentity == identity else { throw WikiError.changedSource }
              if schema.revision == pending.sourceRevision { reviewedSchemaRevision = pending.sourceRevision }
            case .notObserved:
              try self.draftStore.removeKnowledgeSubmission(for: profileRecoveryID)
              throw WikiError.unavailable("관계 정의의 저장이 반영되지 않았습니다. 다시 저장해 주세요.")
            case .uncertain(let diagnostic):
              throw WikiError.unavailable("관계 정의의 이전 저장 결과를 확인하고 있습니다. " + diagnostic)
            }
          }
          guard schema.revision == reviewedSchemaRevision else { throw WikiError.changedSource }
          var profile = schema.profile ?? .personal
          if let predicateDefinition {
            if let existing = profile.predicate(id: predicateDefinition.id) {
              guard try existing.semanticDigest(profileID: profile.profileID)
                == predicateDefinition.semanticDigest(profileID: profile.profileID) else { throw WikiError.changedSource }
            } else {
              profile = .init(profileID: profile.profileID, predicates: profile.predicates + [predicateDefinition])
            }
          }
          guard let definition = profile.predicate(id: predicateID) else { throw WikiError.changedSource }
          // Resolve the display wording after receipt-first recovery, before
          // validating or publishing either source commit.
          let labeled = WikiKnowledgeAssertion(id: id,
            statement: .init(text: definition.label, citations: assertion.statement.citations, origin: assertion.statement.origin),
            polarity: assertion.polarity, conceptIDs: assertion.conceptIDs, conditions: assertion.conditions,
            evidence: assertion.evidence, form: assertion.form, provenance: assertion.provenance)
          let endpointRevisions = Dictionary(uniqueKeysWithValues: references.map { ($0.recordID, expectedConceptRevisions[$0.recordID]!) })
          let path: String?
          let value: WikiKnowledgeAssertion
          if let expectedRevision {
            let current = try await workspace.readKnowledgeAssertion(id: id)
            guard current.revision == expectedRevision, let form = current.assertion.form,
              case .binary = form, folioKnowledgeCanEditPersonalAssertion(current.assertion) else { throw WikiError.changedSource }
            path = current.relativePath
            value = retainingPersonalKnowledgeOrigin(labeled, from: current.assertion)
          } else { path = nil; value = labeled }
          _ = try await workspace.validateKnowledgeRelation(value, candidateProfile: profile,
            expectedSchemaRevision: schema.revision, expectedEndpointRevisions: endpointRevisions)
          try self.requireKnowledgeSaveContext(generation: generation, recoveryScope: recoveryScope)
          if schema.profile == nil || schema.profile?.predicate(id: predicateID) == nil {
            let plan = try await workspace.prepareKnowledgeProfile(profile, expectedRevision: schema.revision, operationID: UUID())
            try self.requireKnowledgeSaveContext(generation: generation, recoveryScope: recoveryScope)
            let submission = FolioSubmittedDocument(id: id, plan: plan, sourceRoot: workspace.root, requestIdentity: identity)
            try self.draftStore.storeKnowledgeSubmission(submission, for: profileRecoveryID)
            do { _ = try await workspace.executeKnowledgeProfile(plan) }
            catch {
              let observation = await submission.observe(in: workspace)
              try self.requireKnowledgeSaveContext(generation: generation, recoveryScope: recoveryScope)
              switch observation {
              case .committed: break
              case .notObserved:
                try self.draftStore.removeKnowledgeSubmission(for: profileRecoveryID)
                throw error
              case .uncertain(let diagnostic): throw WikiError.unavailable(diagnostic)
              }
            }
            schema = try await workspace.readKnowledgeProfile()
            try self.requireKnowledgeSaveContext(generation: generation, recoveryScope: recoveryScope)
            guard schema.revision == plan.resultRevision else { throw WikiError.changedSource }
            try self.draftStore.removeKnowledgeSubmission(for: profileRecoveryID)
          }
          let review = WikiKnowledgeGraphReview(schemaRevision: schema.revision, endpointRevisions: endpointRevisions,
            predicateSemanticDigest: try definition.semanticDigest(profileID: profile.profileID))
          let plan = try await workspace.prepareKnowledgeAssertion(value, relativePath: path,
            expectedRevision: expectedRevision,
            expectedConceptRevisions: endpointRevisions.filter { conceptIDs.contains($0.key) },
            graphReview: review, operationID: UUID())
          return .edit(id: id, plan: plan)
        }, execute: { workspace, plan in try await workspace.executeKnowledgeAssertion(plan) })
    } catch { message = error.localizedDescription; return false }
  }

  @discardableResult func saveKnowledgeConcept(name: String, aliases: [String], domain: String,
    evidence: WikiKnowledgeEvidence, existing: WikiKnowledgeConceptRecord? = nil) async -> Bool {
    let identity: String
    do { identity = "concept:" + SourceDigest.sha256(try JSONEncoder().encode([name, domain, existing?.concept.id ?? ""] + aliases)) }
    catch { message = error.localizedDescription; return false }
    let label: ConceptLabel
    if let current = existing?.concept.labels.first {
      label = .init(language: current.language, preferred: current.preferred,
        aliases: Array(Set([name] + aliases)).filter { $0 != current.preferred }.sorted())
    } else { label = .init(language: "und", preferred: name, aliases: aliases) }
    // Linking does not revoke a previously reviewed definition. The shared
    // record writer already owns label/domain/mention merging; do not copy it here.
    let mention = existing?.concept.mentions.first { $0.evidence.id == evidence.id }
      ?? .init(evidence: evidence)
    guard mention.evidence == evidence else { message = "원문 근거를 다시 확인해 주세요."; return false }
    let concept = WikiKnowledgeConcept(id: existing?.concept.id ?? UUID().uuidString.lowercased(), domain: domain,
      labels: [label], mentions: [mention])
    return await saveKnowledgeRecord(identity: identity, evidence: [evidence], prepare: { workspace in
      if let existing, existing.concept.state == .accepted,
        existing.concept.mentions.contains(mention),
        domain.isEmpty || domain == existing.concept.domain,
        let first = existing.concept.labels.first,
        Set([first.preferred] + first.aliases).isSuperset(of: [name] + aliases) {
        let current = try await workspace.readKnowledgeConcept(id: existing.concept.id)
        guard current.revision == existing.revision else { throw WikiError.changedSource }
        return .existing
      }
      if existing == nil {
        let inventory = try await workspace.knowledgeConceptInventory()
        let names = Set([name] + aliases)
        if let identical = inventory.records.first(where: { record in
          record.concept.state == .accepted && record.concept.domain == domain
            && record.concept.labels.contains { Set([$0.preferred] + $0.aliases).isSuperset(of: names) }
            && record.concept.mentions.contains { $0.evidence == evidence }
        }) {
          _ = try await workspace.readKnowledgeConcept(id: identical.concept.id)
          return .existing
        }
        guard inventory.diagnostics.isEmpty else {
          throw WikiError.unavailable("일부 용어를 확인하지 못해 새 용어의 중복 여부를 확인할 수 없습니다. 기존 기록을 확인한 뒤 다시 연결해 주세요.")
        }
      }
      let plan = try await workspace.prepareKnowledgeConcept(concept, relativePath: existing?.relativePath,
        expectedRevision: existing?.revision, operationID: UUID())
      return .edit(id: concept.id, plan: plan)
    }, execute: { workspace, plan in try await workspace.executeKnowledgeConcept(plan) })
  }

  @discardableResult func saveKnowledgeAssertion(_ assertion: WikiKnowledgeAssertion,
    existing: WikiKnowledgeAssertionRecord? = nil, expectedConceptRevisions: [String: String]? = nil,
    revising: WikiKnowledgeAssertionRecord? = nil) async -> Bool {
    do {
      let digest = try assertion.contentDigest()
      let identity = "assertion:" + (existing?.assertion.id ?? "new") + ":" + digest
      return await saveKnowledgeRecord(identity: identity, evidence: assertion.allEvidence, prepare: { workspace in
        if existing == nil {
          if try await workspace.matchingKnowledgeAssertion(assertion) != nil { return .existing }
        }
        var graph: WikiKnowledgeGraphReview?
        if let previous = assertion.revises {
          let review = try await workspace.knowledgeGraphReview(for: assertion)
          if let revising {
            guard previous.recordID == revising.assertion.id,
              review.endpointRevisions[previous.recordID] == revising.revision else { throw WikiError.changedSource }
          } else {
            guard let existing, existing.assertion.revises == previous,
              try await workspace.readKnowledgeAssertion(id: assertion.id).revision == existing.revision
            else { throw WikiError.changedSource }
          }
          graph = review
        }
        let plan = try await workspace.prepareKnowledgeAssertion(assertion, relativePath: existing?.relativePath,
          expectedRevision: existing?.revision, expectedConceptRevisions: expectedConceptRevisions,
          graphReview: graph, operationID: UUID())
        return .edit(id: assertion.id, plan: plan)
      }, execute: { workspace, plan in try await workspace.executeKnowledgeAssertion(plan) })
    } catch { message = error.localizedDescription; return false }
  }

  @discardableResult func saveOCRCitationMigration(_ review: WikiOCRCitationMigrationReview,
    replacementIDs: [String]) async -> Bool {
    let chosen = review.candidates.filter { replacementIDs.contains($0.id) }
    guard !chosen.isEmpty, chosen.count == Set(replacementIDs).count else {
      message = "대조할 새 인용을 선택해 주세요."; return false
    }
    return await saveKnowledgeRecord(identity: "ocr-migration:" + review.origin.id, evidence: chosen,
      prepare: { workspace in
        switch try await workspace.ocrCitationMigrationState(review.origin) {
        case .saved(let record, _):
          guard record.migration.replacements == chosen else { throw WikiError.conflict("이미 저장한 새 인용을 먼저 확인해 주세요.") }
          return .existing
        case .pending:
          throw WikiError.unavailable("이전 저장 결과를 먼저 확인해 주세요. 이관을 다시 실행하지 않았습니다.")
        case .ready:
          let plan = try await workspace.prepareOCRCitationMigration(review,
            replacementIDs: replacementIDs, operationID: UUID())
          return .edit(id: "ocr-migration-" + review.origin.id, plan: plan)
        }
      }, execute: { workspace, plan in try await workspace.executeOCRCitationMigration(plan) })
  }

  private enum KnowledgePreparation {
    case existing
    case edit(id: String, plan: WikiPreparedEdit)
  }

  private func requireKnowledgeSaveContext(generation: Int, recoveryScope: URL?) throws {
    guard generation == workspaceGeneration, hasOpenWorkspace,
      recoveryScope != nil, recoveryScope == draftStore.recoveryScopeURL else { throw WikiError.changedSource }
  }

  /// One submission owner. A recovered submission is observed before any new prepare or execute.
  private func saveKnowledgeRecord(identity: String, evidence: [WikiKnowledgeEvidence],
    recoveryID: String? = nil,
    prepare: (WikiWorkspace) async throws -> KnowledgePreparation,
    execute: (WikiWorkspace, WikiPreparedEdit) async throws -> WikiWriteReceipt
  ) async -> Bool {
    guard hasOpenWorkspace, let workspace, let recoveryScope = draftStore.recoveryScopeURL, !isBusy else { return false }
    let key = FolioKnowledgeSaves.Key(root: workspace.root, workspaceID: workspace.workspaceID,
      recoveryScope: recoveryScope, question: identity, evidence: evidence)
    guard knowledgeSaves.working.insert(key).inserted else { return false }
    let generation = workspaceGeneration
    isBusy = true; message = nil
    defer {
      knowledgeSaves.working.remove(key)
      if generation == workspaceGeneration { isBusy = false }
    }
    let pending: FolioSubmittedDocument?
    do {
      pending = try recoveryID.flatMap { try draftStore.knowledgeSubmission(for: $0) }
        ?? knowledgeSaves.submissions[key]
    } catch { message = error.localizedDescription; return false }
    if let pending {
      let observation = await pending.observe(in: workspace)
      guard generation == workspaceGeneration, hasOpenWorkspace,
        draftStore.recoveryScopeURL == recoveryScope else { return false }
      switch observation {
      case .committed:
        do { if let recoveryID { try draftStore.removeKnowledgeSubmission(for: recoveryID) } }
        catch { message = error.localizedDescription; return false }
        knowledgeSaves.submissions.removeValue(forKey: key)
        if generation == workspaceGeneration { await refresh() }
        if let previous = pending.requestIdentity, previous != identity {
          if generation == workspaceGeneration { message = "이전 내용은 저장됐습니다. 현재 기록을 연 뒤 새 편집을 이어가세요. 초안은 보존했습니다." }
          return false
        }
        return generation == workspaceGeneration && hasOpenWorkspace
      case .notObserved:
        do { if let recoveryID { try draftStore.removeKnowledgeSubmission(for: recoveryID) } }
        catch { message = error.localizedDescription; return false }
        knowledgeSaves.submissions.removeValue(forKey: key)
        if generation == workspaceGeneration { message = "이전 저장은 반영되지 않았습니다. 저장을 눌러 다시 시도해 주세요." }
      case .uncertain(let diagnostic):
        if generation == workspaceGeneration { message = "저장 결과를 확인하고 있습니다. " + diagnostic }
      }
      return false
    }
    do {
      let prepared = try await prepare(workspace)
      guard generation == workspaceGeneration, hasOpenWorkspace,
        draftStore.recoveryScopeURL == recoveryScope else { return false }
      try Task.checkCancellation()
      switch prepared {
      case .existing: return true
      case .edit(let id, let plan):
        let submission = FolioSubmittedDocument(id: id, plan: plan, sourceRoot: workspace.root, requestIdentity: identity)
        if let recoveryID { try draftStore.storeKnowledgeSubmission(submission, for: recoveryID) }
        knowledgeSaves.submissions[key] = submission
        do { _ = try await execute(workspace, plan) }
        catch {
          let observation = await submission.observe(in: workspace)
          guard generation == workspaceGeneration, hasOpenWorkspace,
            draftStore.recoveryScopeURL == recoveryScope else { return false }
          switch observation {
          case .committed: break
          case .notObserved:
            if let recoveryID { try draftStore.removeKnowledgeSubmission(for: recoveryID) }
            knowledgeSaves.submissions.removeValue(forKey: key)
            throw error
          case .uncertain(let diagnostic):
            if generation == workspaceGeneration { message = "저장 결과를 확인하고 있습니다. " + diagnostic }
            return false
          }
        }
        guard generation == workspaceGeneration, hasOpenWorkspace,
          draftStore.recoveryScopeURL == recoveryScope else { return false }
        if let recoveryID { try draftStore.removeKnowledgeSubmission(for: recoveryID) }
        knowledgeSaves.submissions[key] = nil
        guard generation == workspaceGeneration, hasOpenWorkspace else { return false }
        await refresh()
        return generation == workspaceGeneration && hasOpenWorkspace
      }
    } catch {
      if generation == workspaceGeneration {
        message = (error as? WikiError) == .changedSource
          ? "원문이나 연결한 개념이 바뀌었습니다. 근거를 다시 확인한 뒤 저장해 주세요." : error.localizedDescription
      }
      return false
    }
  }
}

/// The existing forms can edit these shapes without flattening sourced or qualified records.
func folioKnowledgeCanEditPersonalConcept(_ value: WikiKnowledgeConcept) -> Bool {
  switch value.provenance?.origin {
  case .userAuthored: return true
  case .modelProposal, .automation:
    return value.mentions.isEmpty && (value.definition.map { $0.origin == .unquoted && $0.citations.isEmpty } ?? true)
  default: return false
  }
}

func folioKnowledgeCanEditPersonalAssertion(_ value: WikiKnowledgeAssertion) -> Bool {
  guard value.provenance?.origin == .userAuthored || value.provenance?.origin == .modelProposal
    || value.provenance?.origin == .automation else { return false }
  if value.provenance?.origin == .modelProposal || value.provenance?.origin == .automation,
    value.statement.origin != .unquoted || !value.evidence.isEmpty { return false }
  if case .binary(_, _, let object) = value.form {
    return object.node != nil && value.value == nil && value.unit == nil
      && value.edition == nil && value.revises == nil && value.evidence.allSatisfy { $0.role == .support }
      && value.conditions.allSatisfy { $0.origin == .unquoted }
  }
  return value.form == .text && value.statement.origin == .unquoted && value.polarity == .unspecified
    && value.conditions.isEmpty && value.evidence.isEmpty && value.value == nil && value.unit == nil
    && value.edition == nil && value.revises == nil
}

private func retainingPersonalKnowledgeOrigin(_ requested: WikiKnowledgeAssertion,
  from previous: WikiKnowledgeAssertion) -> WikiKnowledgeAssertion {
  .init(id: requested.id, statement: requested.statement, polarity: requested.polarity,
    conceptIDs: requested.conceptIDs, conditions: requested.conditions, value: requested.value,
    unit: requested.unit, edition: requested.edition, evidence: requested.evidence, state: previous.state,
    form: requested.form, provenance: previous.provenance, revises: requested.revises)
}

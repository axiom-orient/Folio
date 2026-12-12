import FolioOntology
import Darwin
import Foundation
import Observation
import FolioKnowledge
import FolioKnowledgeApple

/// One host-owned editing session. Source writes are exclusively KnowledgeKit CAS
/// operations; recovery writes never touch source. Initialization has no effects.
@MainActor @Observable
public final class FolioSession {
  public private(set) var snapshot: FolioWorkspaceSnapshot?
  public private(set) var selectedDocument: FolioDocument?
  public private(set) var isBusy = false
  public var documents: [FolioDocument] { snapshot?.documents ?? [] }
  public var draftText: String { selection?.text ?? "" }
  public var sourceText: String { selection?.original ?? "" }
  public var isDirty: Bool { selection?.isDirty ?? false }
  public var editingTarget: FolioEditingTarget? {
    selection.map { .init(documentID: $0.id, contextID: editingContextID, selectionID: selectionID) }
  }
  public var pendingOperationID: UUID? { selection?.pending?.operationID }
  public var recoverableDrafts: [FolioDocument] { drafts.values.map(\.document).sorted { $0.relativePath < $1.relativePath } }

  public let configuration: FolioConfiguration
  @ObservationIgnored private var workspace: WikiWorkspace?
  @ObservationIgnored private var knowledge: WikiKnowledgeQuery?
  @ObservationIgnored private var recovery: FolioRecoveryStore?
  @ObservationIgnored private var admission: FolioSourceAdmission?
  @ObservationIgnored private var openedState: URL?
  private var drafts: [String: SDKDraft] = [:]
  private var selection: SDKDraft?
  private var isSaving = false
  private var selectionID = UUID()
  public private(set) var editingContextID = UUID()

  public init(configuration: FolioConfiguration) { self.configuration = configuration }

  /// Creates only a previously absent directory. A failure leaves any partially
  /// created source intact for inspection; it never merges or removes host files.
  public static func createWorkspace(at root: URL, name: String, workspaceID: UUID = UUID()) throws {
    guard root.isFileURL, root.path.hasPrefix("/"), !name.isEmpty else { throw FolioError.invalidConfiguration }
    guard mkdir(root.path, mode_t(0o700)) == 0 else { throw FolioError.changedSource }
    try WikiWorkspace.create(at: root, name: name, workspaceID: workspaceID)
  }

  public func openWorkspace(at source: URL, location: FolioSourceLocation = .local) async throws {
    try beginOperation()
    defer { isBusy = false }
    guard source.isFileURL, source.path.hasPrefix("/") else { throw FolioError.invalidConfiguration }
    let root = source.standardizedFileURL.resolvingSymlinksInPath()
    let paths = try FolioStatePaths(configuration: configuration, sourceRoot: root)
    let host = paths.hostDirectory
    let check = try FolioSourceAdmission(location: location, root: root, stateDirectory: host, hostAccess: configuration.sourceAccess)
    let scopeIdentity = FolioRecoveryScope(namespace: configuration.namespace, path: root.path,
      location: location, account: check.accountID)
    let scope = try scopeIdentity.digest
    let sourceID = try WikiWorkspace.identity(at: root, validateSourceAccess: { try check.validate() })
    let state = try paths.workspaceDirectory(scope: scope, workspaceID: sourceID)
    try paths.recordScope(scopeIdentity)
    if openedState?.path == state.path, let workspace {
      let next = try await workspace.refresh()
      try check.validate(); publish(next)
      return
    }
    // Lock the entire ID/location/account scope before opening its derived index.
    let store = try FolioRecoveryStore(directory: state, scope: scope)
    let restored = try store.load()
    let candidate = try WikiWorkspace(root: root, localStateDirectory: state.appendingPathComponent("Index"),
      pdfOCRProvider: configuration.pdfOCRProvider,
      validateSourceAccess: { try check.validate() })
    do {
      guard candidate.workspaceID == sourceID else { throw FolioError.changedSource }
      let next = try await candidate.refresh()
      try check.validate(); try Task.checkCancellation()
      try recovery?.write(drafts)
      await knowledge?.releaseResources()
      try check.validate(); try Task.checkCancellation()
      if let workspace { await workspace.close() }
      workspace = candidate; recovery = store; admission = check; openedState = state
      knowledge = WikiKnowledgeQuery(workspace: candidate,
        embedding: configuration.knowledgeSearchProviders?.embedding,
        relevance: configuration.knowledgeSearchProviders?.relevance,
        policy: configuration.knowledgeSearchProviders?.policy)
      editingContextID = UUID()
      drafts = restored; selection = nil; selectedDocument = nil
      publish(next)
    } catch { await candidate.close(); throw error }
  }

  public func openDocument(id: String) async throws {
    try beginOperation()
    defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    if let restored = drafts[id] {
      selectionID = UUID()
      selection = restored; selectedDocument = restored.document
      return
    }
    guard let document = documents.first(where: { $0.id == id }) else { throw FolioError.noDocument }
    let bytes = try await workspace.source(relativePath: document.relativePath)
    try admission?.validate()
    guard SourceDigest.sha256(bytes) == document.revision, let text = String(data: bytes, encoding: .utf8) else {
      throw FolioError.changedSource
    }
    selectionID = UUID()
    selection = SDKDraft(id: id, title: document.title, path: document.relativePath,
      text: text, original: text, revision: document.revision)
    selectedDocument = document
  }

  /// Checkpoint before publishing the edit. A host must surface a thrown error
  /// and keep its native editor text; do not replace it with an older binding.
  public func updateDraft(_ text: String) throws {
    guard !isBusy || isSaving else { throw FolioError.busy }
    guard var next = selection else { throw FolioError.noDocument }
    next.text = text
    try store(next)
  }

  /// UI-bound variant rejects callbacks from a previous document or account.
  public func updateDraft(_ text: String, target: FolioEditingTarget) throws {
    try validate(target)
    try updateDraft(text)
  }

  private func validate(_ target: FolioEditingTarget) throws {
    guard target == editingTarget else { throw FolioError.changedSource }
  }

  @discardableResult public func save(target: FolioEditingTarget? = nil) async throws -> FolioSaveReceipt {
    if let target { try validate(target) }
    try beginOperation(); isSaving = true
    defer { isBusy = false; isSaving = false }
    guard let workspace, let draft = selection else { throw FolioError.noDocument }
    if let pending = draft.pending { throw FolioError.pendingSave(pending.operationID) }
    guard draft.isDirty else { throw FolioError.noChanges }
    let submitted = try WikiMarkdownParser.document(relativePath: draft.path, bytes: Data(draft.text.utf8))
    guard submitted.id == draft.id else { throw FolioError.documentIdentityChanged }
    try admission?.validate()
    let pending = SDKPendingSave(operationID: UUID(), text: draft.text,
      resultRevision: SourceDigest.sha256(Data(draft.text.utf8)))
    var staged = draft; staged.pending = pending
    try store(staged)
    do {
      let plan = try await workspace.prepareRawSave(relativePath: draft.path,
        expectedRevision: draft.revision, replacement: draft.text, operationID: pending.operationID)
      try admission?.validate()
      let receipt = try await workspace.execute(plan)
      try complete(receipt, pending: pending)
      // Successful source commit remains successful even if projection refresh is unavailable.
      if let next = try? await workspace.refresh() { publish(next) }
      return receiptValue(receipt)
    } catch {
      // A failed preparation has no durable intent. An uncertain execute keeps
      // its operation ID until the host explicitly asks to inspect its status.
      if let status = try? await workspace.operationStatus(pending.operationID), status.state == .notObserved,
        var current = selection, current.pending == pending {
        current.pending = nil
        try? store(current)
      }
      throw error
    }
  }

  /// Query-only reconciliation. No path here executes or retries a source write.
  @discardableResult public func resolvePendingSave(target: FolioEditingTarget? = nil) async throws -> FolioSaveOutcome {
    if let target { try validate(target) }
    try beginOperation()
    defer { isBusy = false }
    guard let workspace, let draft = selection else { throw FolioError.noDocument }
    guard let pending = draft.pending else { throw FolioError.noChanges }
    try admission?.validate()
    let status = try await workspace.operationStatus(pending.operationID)
    try admission?.validate()
    switch status.state {
    case .uncertain: return .uncertain
    case .notObserved:
      var current = draft; current.pending = nil; try store(current)
      return .notObserved
    case .committed:
      guard let receipt = status.receipt else { return .uncertain }
      try complete(receipt, pending: pending)
      return .committed(receiptValue(receipt))
    }
  }

  /// Reads current source without changing a private draft or its baseline.
  public func readCurrentSource(target: FolioEditingTarget? = nil) async throws -> FolioSourceReview {
    if let target { try validate(target) }
    try beginOperation()
    defer { isBusy = false }
    guard let workspace, let draft = selection else { throw FolioError.noDocument }
    try admission?.validate()
    let bytes = try await workspace.source(relativePath: draft.path)
    try admission?.validate()
    guard let text = String(data: bytes, encoding: .utf8) else { throw FolioError.changedSource }
    let document = try WikiMarkdownParser.document(relativePath: draft.path, bytes: bytes)
    guard document.id == draft.id else { throw FolioError.changedSource }
    return .init(documentID: draft.id, relativePath: draft.path,
      revision: SourceDigest.sha256(bytes), text: text, contextID: editingContextID, selectionID: selectionID)
  }

  /// Explicit host/user conflict choice; this never writes source. Saving still
  /// uses CAS, so a source change after review or adoption cannot be overwritten.
  public func adoptReviewedSource(_ review: FolioSourceReview, mergedText: String,
    resolvingPendingSave operationID: UUID? = nil
  ) async throws {
    try beginOperation()
    defer { isBusy = false }
    guard let workspace, var draft = selection else { throw FolioError.noDocument }
    if let pending = draft.pending {
      guard operationID == pending.operationID else { throw FolioError.pendingSave(pending.operationID) }
      // A known commit must be reconciled from its receipt, never abandoned.
      let status = try await workspace.operationStatus(pending.operationID)
      guard status.state != .committed else { throw FolioError.pendingSave(pending.operationID) }
    } else if operationID != nil { throw FolioError.changedSource }
    guard review.contextID == editingContextID, review.selectionID == selectionID, review.documentID == draft.id,
      review.relativePath == draft.path else { throw FolioError.changedSource }
    try admission?.validate()
    let bytes = try await workspace.source(relativePath: draft.path)
    try admission?.validate()
    guard SourceDigest.sha256(bytes) == review.revision else { throw FolioError.changedSource }
    if draft.pending != nil {
      guard let recovery else { throw FolioError.noWorkspace }
      try recovery.archivePending(draft)
      draft.pending = nil
    }
    draft.original = review.text; draft.revision = review.revision; draft.text = mergedText
    try store(draft)
    selectedDocument = draft.document
  }

  /// Convenience for the first 50 results. Use searchPage for complete traversal.
  public func search(_ query: String) async throws -> [FolioSearchResult] {
    try await searchPage(query).results
  }

  public func searchPage(_ query: String,
    continuation: FolioSearchContinuation? = nil
  ) async throws -> FolioSearchPage {
    try beginOperation()
    defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    if let continuation, continuation.contextID != editingContextID { throw FolioError.changedSource }
    try admission?.validate()
    // The existing cursor checks query, source revision, ranking and page size.
    // No Spotlight registration, global search or network service is activated.
    let page = try await workspace.localSearchPage(query, cursor: continuation?.cursor, pageSize: 50)
    try admission?.validate()
    if let current = try await workspace.projection.snapshot() { publish(current) }
    return .init(results: page.hits.map {
      .init(documentID: $0.reference.documentID, sectionID: $0.reference.sectionID,
        title: $0.title, excerpt: $0.snippet)
    }, totalCount: page.totalCount,
      nextContinuation: page.nextCursor.map { .init(contextID: editingContextID, cursor: $0) },
      coverageComplete: page.coverageComplete,
      diagnostics: page.diagnostics.map { $0.path + ": " + $0.reason })
  }

  /// Complete lexical corpus, without loading a model or registering system search.
  public func prepareKnowledgeIndex() async throws -> WikiKnowledgeCoverage {
    try beginOperation(); defer { isBusy = false }
    guard let knowledge else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await knowledge.prepare()
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  /// Exact current-source quotations, not a generated factual answer. Meaning
  /// search is opt-in and requires both host-selected search model stages.
  public func knowledgeAnswer(_ question: String, documentID: String? = nil,
    useSemantic: Bool = false, conceptID: String? = nil) async throws -> WikiKnowledgeAnswer {
    try beginOperation(); defer { isBusy = false }
    guard let knowledge else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await knowledge.answer(question, documentID: documentID,
      useSemantic: useSemantic, conceptID: conceptID)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  /// Source quotations and accepted assertions in one read, with identical
  /// scope, terminology resolution and currentness checks for apps and agents.
  /// Unknown/ambiguous terminology is never silently merged or inferred.
  public func knowledgeLookup(_ question: String, documentID: String? = nil,
    useSemantic: Bool = false, conceptID: String? = nil) async throws -> WikiKnowledgeLookup {
    try beginOperation(); defer { isBusy = false }
    guard let knowledge else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await knowledge.lookup(question, documentID: documentID,
      useSemantic: useSemantic, conceptID: conceptID)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  /// Direct knowledge lookup needs no embedding model or repeated source search.
  public func readKnowledgeConcept(id: String) async throws -> WikiKnowledgeConceptRecord {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await workspace.readKnowledgeConcept(id: id)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  public func prepareKnowledgeConcept(_ concept: WikiKnowledgeConcept, relativePath: String? = nil,
    expectedRevision: String? = nil, operationID: UUID) async throws -> WikiPreparedEdit {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let plan = try await workspace.prepareKnowledgeConcept(concept, relativePath: relativePath,
      expectedRevision: expectedRevision, operationID: operationID)
    try admission?.validate(); try Task.checkCancellation()
    return plan
  }

  /// The host executes only the exact plan the user/agent approved.
  @discardableResult public func executeKnowledgeConcept(_ plan: WikiPreparedEdit) async throws -> WikiWriteReceipt {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let receipt = try await workspace.executeKnowledgeConcept(plan)
    // A known source commit stays committed even if subsequent publication fails.
    if let current = try? await workspace.refresh(), (try? admission?.validate()) != nil { publish(current) }
    return receipt
  }

  public func knowledgeConceptOperationStatus(operationID: UUID) async throws -> WikiKnowledgeConceptOperationStatus {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let status = try await workspace.knowledgeConceptOperationStatus(operationID: operationID)
    try admission?.validate(); try Task.checkCancellation()
    return status
  }

  public func savedAppleOCRCitation(notePath: String, noteRevision: String, attachmentPath: String,
    pageIndex: Int, evidenceID: String) async throws -> WikiOCRCitationOrigin? {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let value = try await workspace.savedAppleOCRCitation(notePath: notePath, noteRevision: noteRevision,
      attachmentPath: attachmentPath, pageIndex: pageIndex, evidenceID: evidenceID)
    try admission?.validate(); try Task.checkCancellation()
    return value
  }

  public func reviewOCRCitationMigration(_ origin: WikiOCRCitationOrigin) async throws -> WikiOCRCitationMigrationReview {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let value = try await workspace.reviewOCRCitationMigration(origin)
    try admission?.validate(); try Task.checkCancellation()
    return value
  }

  public func prepareOCRCitationMigration(_ review: WikiOCRCitationMigrationReview,
    replacementIDs: [String], operationID: UUID) async throws -> WikiPreparedEdit {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let plan = try await workspace.prepareOCRCitationMigration(review, replacementIDs: replacementIDs, operationID: operationID)
    try admission?.validate(); try Task.checkCancellation()
    return plan
  }

  @discardableResult public func executeOCRCitationMigration(_ plan: WikiPreparedEdit) async throws -> WikiWriteReceipt {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let receipt = try await workspace.executeOCRCitationMigration(plan)
    if let current = try? await workspace.refresh(), (try? admission?.validate()) != nil { publish(current) }
    return receipt
  }

  public func ocrCitationMigrationOperationStatus(operationID: UUID) async throws -> WikiOCRCitationMigrationOperationStatus {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let value = try await workspace.ocrCitationMigrationOperationStatus(operationID: operationID)
    try admission?.validate(); try Task.checkCancellation()
    return value
  }

  public func ocrCitationMigrationState(_ origin: WikiOCRCitationOrigin) async throws -> WikiOCRCitationMigrationState {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let value = try await workspace.ocrCitationMigrationState(origin)
    try admission?.validate(); try Task.checkCancellation()
    return value
  }

  public func previewOCRCitationMigration(_ record: WikiOCRCitationMigrationRecord) async throws -> WikiKnowledgePDFPreview {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let value = try await workspace.previewOCRCitationMigration(record)
    try admission?.validate(); try Task.checkCancellation()
    return value
  }

  public func readKnowledgeEvidence(_ evidence: WikiKnowledgeEvidence) async throws -> String {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let text = try await workspace.readKnowledgeEvidence(evidence)
    try admission?.validate(); try Task.checkCancellation()
    return text
  }

  public func readKnowledgeAssertion(id: String) async throws -> WikiKnowledgeAssertionRecord {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await workspace.readKnowledgeAssertion(id: id)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  /// An explicit review snapshot keeps changed Concept links separate from current knowledge.
  /// The original quotations must still match before the host can show the review.
  public func reviewKnowledgeAssertion(id: String) async throws -> WikiKnowledgeAssertionReview {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await workspace.reviewKnowledgeAssertion(id: id)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  /// Structured knowledge lookup requires neither an embedding nor a generation model.
  public func knowledgeAssertions(conceptID: String? = nil, documentID: String? = nil,
    unit: String? = nil, edition: String? = nil, query: String? = nil, limit: Int = 20
  ) async throws -> WikiKnowledgeAssertionInventory {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await workspace.knowledgeAssertionInventory(conceptID: conceptID, documentID: documentID,
      unit: unit, edition: edition, query: query, limit: limit)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  /// Reports authored facet differences without inferring contradiction or converting units.
  public func compareKnowledgeAssertions(conceptID: String, documentID: String? = nil,
    query: String? = nil, limit: Int = 20) async throws -> WikiKnowledgeAssertionComparison {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await workspace.compareKnowledgeAssertions(conceptID: conceptID,
      documentID: documentID, query: query, limit: limit)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  public func prepareKnowledgeAssertion(_ assertion: WikiKnowledgeAssertion, relativePath: String? = nil,
    expectedRevision: String? = nil, expectedConceptRevisions: [String: String]? = nil,
    graphReview: WikiKnowledgeGraphReview? = nil,
    operationID: UUID) async throws -> WikiPreparedEdit {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let plan = try await workspace.prepareKnowledgeAssertion(assertion, relativePath: relativePath,
      expectedRevision: expectedRevision, expectedConceptRevisions: expectedConceptRevisions,
      graphReview: graphReview, operationID: operationID)
    try admission?.validate(); try Task.checkCancellation()
    return plan
  }

  @discardableResult public func executeKnowledgeAssertion(_ plan: WikiPreparedEdit) async throws -> WikiWriteReceipt {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let receipt = try await workspace.executeKnowledgeAssertion(plan)
    if let current = try? await workspace.refresh(), (try? admission?.validate()) != nil { publish(current) }
    return receipt
  }

  public func knowledgeAssertionOperationStatus(operationID: UUID) async throws -> WikiKnowledgeAssertionOperationStatus {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let status = try await workspace.knowledgeAssertionOperationStatus(operationID: operationID)
    try admission?.validate(); try Task.checkCancellation()
    return status
  }

  public func knowledgeEvidenceContext(_ evidence: WikiKnowledgeEvidence, limit: Int = 8) async throws -> WikiKnowledgeEvidenceContext {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await workspace.knowledgeEvidenceContext(evidence, limit: limit)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  /// The host selects a provider. No default backend, file tools or implicit approval are installed.
  public func proposeKnowledgeAssertions(_ question: String, evidence: [WikiKnowledgeEvidence],
    conceptIDs: [String] = [], provider: (any WikiKnowledgeAssertionExtractionProvider)? = nil
  ) async throws -> [WikiKnowledgeAssertionProposal] {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let proposer = WikiKnowledgeAssertionProposer(workspace: workspace, provider: provider)
    let result = try await proposer.propose(question: question, evidence: evidence, conceptIDs: conceptIDs)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  public func prepareKnowledgeAssertion(_ proposal: WikiKnowledgeAssertionProposal, relativePath: String? = nil,
    expectedRevision: String? = nil, operationID: UUID) async throws -> WikiPreparedEdit {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let plan = try await workspace.prepareKnowledgeAssertion(proposal, relativePath: relativePath,
      expectedRevision: expectedRevision, operationID: operationID)
    try admission?.validate(); try Task.checkCancellation()
    return plan
  }

  public func previewKnowledgePDF(_ evidence: WikiKnowledgeEvidence) async throws -> WikiKnowledgePDFPreview {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let preview = try await workspace.previewKnowledgePDF(evidence)
    try admission?.validate(); try Task.checkCancellation()
    return preview
  }

  /// A bounded, unreviewed structural observation of the current original PDF.
  public func knowledgePDFStructure(_ evidence: WikiKnowledgeEvidence) async throws -> WikiKnowledgePDFStructure {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await workspace.knowledgePDFStructure(evidence)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }

  /// The host awaits this before releasing security-scoped URLs, changing its
  /// account or protected-data access. Drafts remain on disk after close.
  public func close() async throws {
    try beginOperation()
    defer { isBusy = false }
    try recovery?.write(drafts)
    await knowledge?.releaseResources()
    if let workspace { await workspace.close() }
    workspace = nil; knowledge = nil; recovery = nil; admission = nil; openedState = nil
    editingContextID = UUID()
    selection = nil; selectedDocument = nil; snapshot = nil; drafts = [:]
  }

  private func beginOperation() throws {
    guard !isBusy else { throw FolioError.busy }
    isBusy = true
  }
  private func store(_ draft: SDKDraft) throws {
    guard let recovery else { throw FolioError.noWorkspace }
    var updated = drafts
    if draft.isDirty || draft.pending != nil { updated[draft.id] = draft }
    else { updated.removeValue(forKey: draft.id) }
    try recovery.write(updated)
    drafts = updated; selection = draft
  }
  private func complete(_ receipt: WikiWriteReceipt, pending: SDKPendingSave) throws {
    guard var current = selection, current.pending == pending,
      receipt.operationID == pending.operationID, receipt.relativePath == current.path,
      receipt.sourceRevision == pending.resultRevision else { throw FolioError.changedSource }
    current.original = pending.text; current.revision = receipt.sourceRevision; current.pending = nil
    if let source = try? WikiMarkdownParser.document(relativePath: current.path, bytes: Data(pending.text.utf8)),
      source.id == current.id { current.title = source.title }
    try store(current)
    selectedDocument = current.document
  }
  private func receiptValue(_ receipt: WikiWriteReceipt) -> FolioSaveReceipt {
    .init(operationID: receipt.operationID, sourceRevision: receipt.sourceRevision, diagnostic: receipt.diagnostic)
  }
  private func publish(_ source: WikiSnapshot) {
    snapshot = .init(id: source.workspace.id, name: source.workspace.name,
      documents: source.documents.map { .init(id: $0.id, title: $0.title, relativePath: $0.relativePath, revision: $0.revision) },
      diagnostics: source.diagnostics.map { $0.path + ": " + $0.reason }, coverageComplete: source.coverageComplete)
  }
}

extension FolioSession {
  /// One mounted host context; tool arguments cannot change its workspace or source admission.
  public func knowledgeTools(access: FolioKnowledgeToolAccess = .readOnly,
    producerID: String = "folio.agent-tools", origin: KnowledgeProvenance.Origin = .modelProposal
  ) throws -> FolioKnowledgeTools {
    _ = try knowledgeToolRecovery(contextID: editingContextID)
    return try FolioKnowledgeTools(session: self, contextID: editingContextID, access: access, producerID: producerID, origin: origin)
  }

  func commandResourcesDirectory(contextID: UUID) throws -> URL {
    _ = try knowledgeToolRecovery(contextID: contextID)
    guard let openedState else { throw FolioError.noWorkspace }
    return openedState.appendingPathComponent("ToolResources", isDirectory: true)
  }

  func withWorkspaceRead<Result: Sendable>(_ read: (WikiWorkspace) async throws -> Result) async throws -> Result {
    try await withKnowledgeGraphRead(read)
  }

  func withWorkspaceWrite<Result: Sendable>(_ write: (WikiWorkspace) async throws -> Result) async throws -> Result {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate(); try Task.checkCancellation()
    let result = try await write(workspace)
    if let current = try? await workspace.refresh(), (try? admission?.validate()) != nil { publish(current) }
    return result
  }

  func knowledgeToolCheckpoint(_ id: UUID, contextID: UUID) throws -> Data? {
    let store = try knowledgeToolRecovery(contextID: contextID)
    let result = try store.knowledgeToolCheckpoint(id)
    _ = try knowledgeToolRecovery(contextID: contextID)
    return result
  }

  func storeKnowledgeToolCheckpoint(_ data: Data?, id: UUID, contextID: UUID) throws {
    let store = try knowledgeToolRecovery(contextID: contextID)
    try store.storeKnowledgeToolCheckpoint(data, id: id)
    _ = try knowledgeToolRecovery(contextID: contextID)
  }

  func knowledgeToolCheckpointIDs(contextID: UUID) throws -> (ids: [UUID], complete: Bool) {
    let store = try knowledgeToolRecovery(contextID: contextID)
    let result = try store.knowledgeToolCheckpointIDs()
    _ = try knowledgeToolRecovery(contextID: contextID)
    return result
  }

  func knowledgeToolSourceRevision(path: String, contextID: UUID) async throws -> String? {
    _ = try knowledgeToolRecovery(contextID: contextID)
    guard let workspace else { throw FolioError.noWorkspace }
    try beginOperation(); defer { isBusy = false }
    do {
      let bytes = try await workspace.source(relativePath: path)
      _ = try knowledgeToolRecovery(contextID: contextID, duringOperation: true)
      try Task.checkCancellation()
      return SourceDigest.sha256(bytes)
    } catch {
      _ = try knowledgeToolRecovery(contextID: contextID, duringOperation: true)
      try Task.checkCancellation()
      let failure = error as NSError
      if failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOENT)
        || failure.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(failure.code) {
        return nil
      }
      throw error
    }
  }

  private func knowledgeToolRecovery(contextID: UUID, duringOperation: Bool = false) throws -> FolioRecoveryStore {
    guard duringOperation || !isBusy else { throw FolioError.busy }
    guard contextID == editingContextID else { throw FolioError.changedSource }
    guard let workspace, let recovery, let admission, snapshot?.id == workspace.workspaceID else { throw FolioError.noWorkspace }
    try admission.validate()
    guard try WikiWorkspace.identity(at: workspace.root, validateSourceAccess: { try admission.validate() }) == workspace.workspaceID else {
      throw FolioError.changedSource
    }
    return recovery
  }

  public func prepareKnowledgeRetirement(_ reference: RecordReference,
    expectedRevision: String, operationID: UUID
  ) async throws -> WikiPreparedEdit {
    try await withKnowledgeGraphRead {
      try await $0.prepareKnowledgeRetirement(reference, expectedRevision: expectedRevision, operationID: operationID)
    }
  }

  /// Resolve one personal term without searching the source corpus or calling a model.
  public func knowledgeContext(_ name: String, conceptID: String? = nil) async throws -> WikiKnowledgeContext {
    try await withKnowledgeGraphRead { try await $0.knowledgeContext(name, conceptID: conceptID) }
  }

  /// Personal knowledge is an explicit scope, separate from the source-only answer contract.
  public func knowledgeGraphInventory(documentID: String? = nil,
    includePersonal: Bool = true) async throws -> WikiKnowledgeGraphInventory {
    try await withKnowledgeGraphRead {
      try await $0.knowledgeGraphInventory(documentID: documentID, includePersonal: includePersonal)
    }
  }

  public func knowledgeGraphNodes(query: String? = nil, nodeKinds: Set<ConceptKind> = [],
    recordKinds: Set<RecordReference.Kind> = [], documentID: String? = nil, includePersonal: Bool = true, cursor: String? = nil,
    limit: Int = 50) async throws -> WikiKnowledgeGraphNodePage {
    try await withKnowledgeGraphRead {
      try await $0.knowledgeGraphNodes(query: query, nodeKinds: nodeKinds, recordKinds: recordKinds, documentID: documentID,
        includePersonal: includePersonal, cursor: cursor, limit: limit)
    }
  }

  /// Structural existence and evidence currentness remain separate; quotations still use the strict reader.
  public func knowledgeGraphNode(_ reference: RecordReference, documentID: String? = nil,
    includePersonal: Bool = true) async throws -> WikiKnowledgeGraphNode {
    try await withKnowledgeGraphRead {
      try await $0.knowledgeGraphNode(reference, documentID: documentID, includePersonal: includePersonal)
    }
  }

  public func knowledgeGraphNeighborhood(node: RecordReference, depth: Int = 1,
    documentID: String? = nil, includePersonal: Bool = true) async throws -> WikiKnowledgeGraphNeighborhood {
    try await withKnowledgeGraphRead {
      try await $0.knowledgeGraphNeighborhood(node: node, depth: depth,
        documentID: documentID, includePersonal: includePersonal)
    }
  }

  public func knowledgeGraphRelations(node: RecordReference, maximumDepth: Int = 16,
    documentID: String? = nil, includePersonal: Bool = true) async throws -> WikiKnowledgeGraphNeighborhood {
    try await withKnowledgeGraphRead {
      try await $0.knowledgeGraphRelations(node: node, maximumDepth: maximumDepth,
        documentID: documentID, includePersonal: includePersonal)
    }
  }

  public func knowledgeGraphPaths(from: RecordReference, to: RecordReference,
    maxDepth: Int = 2, predicateIDs: Set<String> = [], documentID: String? = nil,
    includePersonal: Bool = true) async throws -> WikiKnowledgeGraphPaths {
    try await withKnowledgeGraphRead {
      try await $0.knowledgeGraphPaths(from: from, to: to, maxDepth: maxDepth, predicateIDs: predicateIDs,
        documentID: documentID, includePersonal: includePersonal)
    }
  }

  public func validateKnowledgeGraph(documentID: String? = nil,
    includePersonal: Bool = true) async throws -> WikiKnowledgeGraphValidationReport {
    try await withKnowledgeGraphRead {
      try await $0.validateKnowledgeGraph(documentID: documentID, includePersonal: includePersonal)
    }
  }

  public func readKnowledgeProfile() async throws -> (profile: OntologyProfile?, revision: String?) {
    try await withKnowledgeGraphRead { try await $0.readKnowledgeProfile() }
  }

  /// Hosts display these exact endpoint revisions and predicate meaning before preparing a binary save.
  public func knowledgeGraphReview(for assertion: WikiKnowledgeAssertion) async throws -> WikiKnowledgeGraphReview {
    try await withKnowledgeGraphRead { try await $0.knowledgeGraphReview(for: assertion) }
  }

  public func prepareKnowledgeProfile(_ profile: OntologyProfile, expectedRevision: String?,
    operationID: UUID) async throws -> WikiPreparedEdit {
    try await withKnowledgeGraphRead {
      try await $0.prepareKnowledgeProfile(profile, expectedRevision: expectedRevision, operationID: operationID)
    }
  }

  /// Profile and relation saves are separate source commits, using the existing CAS writer and receipt.
  @discardableResult public func executeKnowledgeProfile(_ plan: WikiPreparedEdit) async throws -> WikiWriteReceipt {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let receipt = try await workspace.executeKnowledgeProfile(plan)
    if let current = try? await workspace.refresh(), (try? admission?.validate()) != nil { publish(current) }
    return receipt
  }

  /// Observe the original operation after a lost response; never replays a profile save.
  public func knowledgeProfileOperationStatus(operationID: UUID) async throws -> WikiOperationStatus {
    try await withKnowledgeGraphRead { try await $0.operationStatus(operationID) }
  }

  public func exportKnowledgeGraphJSONLD(documentID: String? = nil, includePersonal: Bool = true,
    includeDerived: Bool = false) async throws -> WikiKnowledgeGraphExport {
    try await withKnowledgeGraphRead {
      try await $0.exportKnowledgeGraphJSONLD(documentID: documentID,
        includePersonal: includePersonal, includeDerived: includeDerived)
    }
  }

  public func knowledgeSuggestionOverview() async throws -> WikiKnowledgeSuggestionOverview {
    try await withKnowledgeGraphRead { try await $0.knowledgeSuggestionOverview() }
  }

  public func analyzeKnowledgeLibrary(
    provider: any WikiKnowledgeSuggestionProvider = FolioOnDeviceKnowledgeSuggestions()
  ) async throws -> WikiKnowledgeSuggestionOverview {
    try await withKnowledgeGraphRead { try await $0.analyzeKnowledgeLibrary(provider: provider) }
  }

  public func knowledgeSuggestionSources(documentID: String) async throws -> [WikiKnowledgeSource] {
    try await withKnowledgeGraphRead { try await $0.knowledgeSuggestionSources(documentID: documentID) }
  }

  public func knowledgeSuggestionReview(for source: WikiKnowledgeSource) async throws -> WikiKnowledgeSuggestionReview {
    try await withKnowledgeGraphRead { try await $0.knowledgeSuggestionReview(for: source) }
  }

  public func generateKnowledgeSuggestions(for source: WikiKnowledgeSource,
    provider: any WikiKnowledgeSuggestionProvider = FolioOnDeviceKnowledgeSuggestions(), maximumBatches: Int = 8) async throws -> WikiKnowledgeSuggestionReview {
    // The workspace serializes extraction and checks source revisions after inference.
    // Do not hold the editor busy while an on-device model is generating.
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate()
    let result = try await workspace.generateKnowledgeSuggestions(for: source, provider: provider, maximumBatches: maximumBatches)
    guard self.workspace === workspace else { throw FolioError.changedSource }
    try admission?.validate()
    return result
  }

  public func reviewKnowledgeSuggestion(_ id: String, source: WikiKnowledgeSource,
    decision: WikiKnowledgeSuggestionDecision) async throws -> WikiKnowledgeSuggestionReview {
    try await withWorkspaceWrite { try await $0.reviewKnowledgeSuggestion(id, source: source, decision: decision) }
  }

  public func knowledgeMapPage(scope: WikiKnowledgeGraphScope = .init(), focus: RecordReference? = nil,
    query: String = "", depth: Int = 1, cursor: String? = nil, limit: Int = 40) async throws -> WikiKnowledgeMapPage {
    try await withKnowledgeGraphRead {
      try await $0.knowledgeMapPage(scope: scope, focus: focus, query: query, depth: depth, cursor: cursor, limit: limit)
    }
  }

  private func withKnowledgeGraphRead<Result: Sendable>(
    _ read: (WikiWorkspace) async throws -> Result
  ) async throws -> Result {
    try beginOperation(); defer { isBusy = false }
    guard let workspace else { throw FolioError.noWorkspace }
    try admission?.validate(); try Task.checkCancellation()
    let result = try await read(workspace)
    try admission?.validate(); try Task.checkCancellation()
    return result
  }
}

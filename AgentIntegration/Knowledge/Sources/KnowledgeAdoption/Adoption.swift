import Foundation
import KnowledgeCitations
import KnowledgeWorkspace
import KnowledgeDrafts
import ReceiptReview
import FolioKnowledge
import FolioKnowledgeApple

public enum AdoptionIssue: Error, Sendable {
    case notAuthorized, inconsistentPlan
    /// A prepare or execute call was made. The host should inspect this operation
    /// before deciding whether to retry. Cancellation is not proof of rollback.
    case inspectOperation(UUID, cause: any Error)
}

/// Only a human-facing host should link this target. Provide separate authorization
/// for local operation metadata and explicit review of the exact replacement.
/// The provider, retrieved text and agent are never approval authorities.
public struct Adoption: Sendable {
    public let draft: SelectedDraft
    public let preview: WikiPreparedEdit

    private init(draft: SelectedDraft, preview: WikiPreparedEdit) {
        self.draft = draft
        self.preview = preview
    }

    /// The host must retain operationID before calling this. Folio records private
    /// operation metadata while preparing, even if the user later declines.
    public static func prepare(_ draft: SelectedDraft, operationID: UUID,
                               authorizePreparation: @Sendable (SelectedDraft, UUID) async throws -> Bool)
        async throws -> Adoption {
        guard try await authorizePreparation(draft, operationID) else { throw AdoptionIssue.notAuthorized }
        try await draft.recheck(.prepareAdoption)
        try await draft.reader.checkRefresh(draft.citation.selection, for: .prepareAdoption)
        do {
            let plan = try await draft.reader.workspace.prepareKnowledgeAssertion(
                draft.proposal, operationID: operationID)
            guard plan.operationID == operationID, plan.workspaceID == draft.citation.selection.binding.workspaceID,
                  plan.expectedRevision == nil, plan.before.isEmpty,
                  plan.after.utf8.elementsEqual(plan.replacementBytes),
                  SourceDigest.sha256(plan.replacementBytes) == plan.resultRevision else {
                throw AdoptionIssue.inconsistentPlan
            }
            try await draft.reader.checkRefresh(draft.citation.selection, for: .prepareAdoption)
            return Adoption(draft: draft, preview: plan)
        } catch {
            throw AdoptionIssue.inspectOperation(operationID, cause: error)
        }
    }

    /// The trusted UI must show the actual quotation, proposed text and plan.
    /// An affirmative result may authorize just this operation, once.
    public func apply(confirm: @Sendable (Adoption) async throws -> Bool) async throws -> WikiWriteReceipt {
        guard try await confirm(self) else { throw AdoptionIssue.notAuthorized }
        try await draft.recheck(.applyAdoption)
        try await draft.reader.checkRefresh(draft.citation.selection, for: .applyAdoption)
        do {
            let receipt = try await draft.reader.workspace.executeKnowledgeAssertion(
                preview, idempotencyKey: preview.operationID.uuidString.lowercased())
            guard case .recorded(.succeeded(_)) = reviewWrite(receipt, for: preview, in: draft.reader.workspace)
            else { throw AdoptionIssue.inconsistentPlan }
            try await draft.reader.checkRefresh(draft.citation.selection, for: .applyAdoption)
            return receipt
        } catch {
            throw AdoptionIssue.inspectOperation(preview.operationID, cause: error)
        }
    }
}

/// Read receipts independently of the ability to read the old citation.
/// The host must use the originally authorized workspace and operation ID.
public func inspectAdoption(in workspace: WikiWorkspace, operationID: UUID,
                            authorize: @Sendable (UUID, UUID) async throws -> Void)
    async throws -> WikiOperationStatus {
    try await authorize(workspace.workspaceID, operationID)
    try Task.checkCancellation()
    let value = try await workspace.operationStatus(operationID)
    try await authorize(workspace.workspaceID, operationID)
    try Task.checkCancellation()
    return value
}

/// This stronger read may consult the original and related records. Only for
/// callers authorized for that wider scope. A missing plan is not a success.
public func inspectAssertion(in workspace: WikiWorkspace, operationID: UUID,
                             authorizeSources: @Sendable (UUID, UUID) async throws -> Void)
    async throws -> WikiKnowledgeAssertionOperationStatus {
    try await authorizeSources(workspace.workspaceID, operationID)
    try Task.checkCancellation()
    let value = try await workspace.knowledgeAssertionOperationStatus(operationID: operationID)
    try await authorizeSources(workspace.workspaceID, operationID)
    try Task.checkCancellation()
    return value
}

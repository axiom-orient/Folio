import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import ReceiptReview

private struct PlanKey: Equatable, Sendable {
    let workspace: UUID
    let operation: UUID
    let path: [UInt8]
    let previous: String?
    let result: String
    let keyDigest: String?
}

func reviewWrite(_ receipt: WikiWriteReceipt, for plan: WikiPreparedEdit,
                 in workspace: WikiWorkspace, history: ReceiptHistory = .unknown) -> ReceiptDecision {
    let expected = PlanKey(
        workspace: plan.workspaceID, operation: plan.operationID, path: Array(plan.relativePath.utf8),
        previous: plan.expectedRevision, result: plan.resultRevision,
        keyDigest: SourceDigest.sha256(plan.operationID.uuidString.lowercased()))
    let actual = PlanKey(
        workspace: workspace.workspaceID, operation: receipt.operationID, path: Array(receipt.relativePath.utf8),
        previous: receipt.previousRevision, result: receipt.sourceRevision, keyDigest: receipt.idempotencyKeySHA256)
    return reviewReceipt(expected: expected, history: history, observation: .terminal(
        actual, .succeeded(receipt.projectionUpdated ? .projectionUpdated : .projectionPending)))
}

/// Read the record again without reissuing a write. This recognizes the
/// lowercase UUID key used by Adoption.apply, not arbitrary Folio edits.
/// Review the source's currentness separately with inspectAssertion.
public func reviewAdoption(
    _ plan: WikiPreparedEdit, in workspace: WikiWorkspace, history: ReceiptHistory = .unknown,
    authorize: @Sendable (UUID, UUID) async throws -> Void
) async throws -> ReceiptDecision {
    guard workspace.workspaceID == plan.workspaceID, plan.expectedRevision == nil, plan.before.isEmpty,
          plan.after.utf8.elementsEqual(plan.replacementBytes),
          SourceDigest.sha256(plan.replacementBytes) == plan.resultRevision else {
        return .unresolved(.wrongOperation)
    }
    let status = try await inspectAdoption(in: workspace, operationID: plan.operationID, authorize: authorize)
    guard status.operationID == plan.operationID else { return .unresolved(.wrongOperation) }
    switch status.state {
    case .committed:
        guard let receipt = status.receipt else { return .unresolved(.historyConflict) }
        return reviewWrite(receipt, for: plan, in: workspace, history: history)
    case .notObserved:
        guard status.receipt == nil else { return .unresolved(.historyConflict) }
        return reviewReceipt(expected: plan.operationID, history: history,
                             ordering: .noSuchAssurance, observation: .absent(status.operationID))
    case .uncertain:
        guard status.receipt == nil else { return .unresolved(.historyConflict) }
        return reviewReceipt(expected: plan.operationID, history: history, observation: .pending(status.operationID))
    @unknown default:
        return .unresolved(.lookupUnavailable)
    }
}

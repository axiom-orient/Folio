import Foundation
import KnowledgeCitations
import KnowledgeWorkspace
import FolioKnowledge
import FolioKnowledgeApple

public enum DraftIssue: Error, Sendable {
    case noCompleteBlock, mismatchedEvidence, noEvidence
}

/// The host supplies an admitted Markdown source, not a path chosen by the model.
/// Folio reads the selected document to split it. The model gets only complete
/// blocks within the chosen lines, their IDs, titles, locations and the question.
public struct DraftSession: Sendable {
    private let reader: KnowledgeReader
    private let proposer: WikiKnowledgeAssertionProposer

    /// Reuse one session per workspace and local extraction provider. Only the
    /// host may choose the provider; the protocol alone does not prove locality.
    public init(reader: KnowledgeReader, trustedLocalProvider: any WikiKnowledgeAssertionExtractionProvider) {
        self.reader = reader
        self.proposer = WikiKnowledgeAssertionProposer(workspace: reader.workspace, provider: trustedLocalProvider)
    }

    public func proposals(question: String, in selection: LineSelection,
                          source: WikiKnowledgeSource) async throws -> [SelectedDraft] {
        let current = try await reader.read(selection, for: .localDraft)
        let binding = selection.binding
        guard source.kind == .markdown, source.documentID.utf8.elementsEqual(binding.documentID.utf8),
              source.documentPath.utf8.elementsEqual(binding.relativePath.utf8),
              source.relativePath.utf8.elementsEqual(binding.relativePath.utf8),
              source.documentRevision == current.section.sourceRevision,
              source.revision == current.section.sourceRevision else { throw CitationFailure.wrongSource }
        let blocks = try await reader.workspace.knowledgeBlocks(for: source).evidence
        let admitted = blocks.filter { item in
            guard case let .markdown(section, range) = item.location else { return false }
            return section == current.section && item.source == source && item.pdfRegion == nil
                && current.range.lowerBound <= range.lowerBound && range.lowerBound < range.upperBound
                && range.upperBound <= current.range.upperBound
        }
        guard !admitted.isEmpty else { throw DraftIssue.noCompleteBlock }
        _ = try await check(current, using: reader, purpose: .localDraft)
        let drafts = try await proposer.propose(question: question, evidence: admitted)
        _ = try await check(current, using: reader, purpose: .localDraft)
        return try drafts.map { proposal in
            guard proposal.assertion.state == .draft,
                  !proposal.assertion.allEvidence.isEmpty else { throw DraftIssue.noEvidence }
            guard proposal.assertion.allEvidence.allSatisfy({ admitted.contains($0) }) else {
                throw DraftIssue.mismatchedEvidence
            }
            return SelectedDraft(reader: reader, citation: current, proposal: proposal)
        }
    }
}

/// No public initializer. A draft is not a write plan or a shared fact.
public struct SelectedDraft: Sendable {
    package let reader: KnowledgeReader
    public let citation: LinkedCitation
    public let proposal: WikiKnowledgeAssertionProposal

    fileprivate init(reader: KnowledgeReader, citation: LinkedCitation, proposal: WikiKnowledgeAssertionProposal) {
        self.reader = reader
        self.citation = citation
        self.proposal = proposal
    }

    package func recheck(_ purpose: EvidenceUse) async throws {
        _ = try await check(citation, using: reader, purpose: purpose)
        _ = try await reader.workspace.readKnowledgeEvidence(proposal.assertion.allEvidence)
        try Task.checkCancellation()
    }
}

private func check(_ previous: LinkedCitation, using reader: KnowledgeReader,
                   purpose: EvidenceUse) async throws -> LinkedCitation {
    let latest = try await reader.read(previous.selection, for: purpose)
    guard latest.section == previous.section, latest.range == previous.range,
          latest.quoteSHA256 == previous.quoteSHA256 else { throw CitationFailure.changed }
    return latest
}

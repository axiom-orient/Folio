import Foundation
import EmbeddingCore
import KnowledgeCitations
import KnowledgeWorkspace
import ReadingList
import ScopedSearch

extension ReadingList {
    private func visible() async throws -> VisibleCatalog {
        let entries = try await current(for: .localEmbedding)
        return try VisibleCatalog(scope: scope, version: version, items: entries.map {
            .init(id: $0.key, revision: $0.citation.section.sourceRevision, text: $0.citation.quote)
        })
    }

    /// For a small, explicitly selected list. No generation model or service.
    /// Re-read only from the original selections, never from the model's text.
    public func findPassages(question: String, limit: Int,
                             using model: any EmbeddingModel) async throws -> [LinkedCitation] {
        guard !question.contains("\0"), !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              limit > 0 else { throw CatalogFailure.invalidQuery }
        let visible = try await self.visible()
        let index = try await ScopedIndex(visible: visible, using: model) { expectedScope, expectedVersion, id in
            guard expectedScope.utf8.elementsEqual(self.scope.utf8),
                  expectedVersion.utf8.elementsEqual(self.version.utf8) else { throw CatalogFailure.changed }
            let item = try await self.currentItem(id, for: .localEmbedding)
            return VisibleCatalog.Item(id: item.key, revision: item.citation.section.sourceRevision,
                                       text: item.citation.quote)
        }
        let hits = try await index.matches(question, limit: limit, using: model) {
            try await self.visible()
        }
        let latest = try await current(for: .localEmbedding)
        try visible.requireCurrent(VisibleCatalog(scope: scope, version: version, items: latest.map {
            .init(id: $0.key, revision: $0.citation.section.sourceRevision, text: $0.citation.quote)
        }))
        try Task.checkCancellation()
        let byID = Dictionary(uniqueKeysWithValues: latest.map { ($0.key, $0.citation) })
        return try hits.map { hit in
            guard let result = byID[hit.id], result.section.sourceRevision.utf8.elementsEqual(hit.revision.utf8) else {
                throw CitationFailure.changed
            }
            return result
        }
    }
}

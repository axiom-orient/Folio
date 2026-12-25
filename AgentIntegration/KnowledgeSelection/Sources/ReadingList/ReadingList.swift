import Foundation
import KnowledgeCitations
import KnowledgeWorkspace

public enum SelectionIssue: Error, Equatable, Sendable {
    case invalidList, emptyQuestion, unknownChoice
}

/// A caller-selected list, never an implicit scan. The scope and version must
/// change when the visible set or account changes. Authority stays with the host.
public struct ReadingList: Sendable {
    public struct Entry: Sendable {
        public let key: String
        public let citation: LinkedCitation
    }

    public let scope: String
    public let version: String
    private let reader: KnowledgeReader
    private let selections: [LineSelection]
    private let checkScope: @Sendable (_ scope: String, _ version: String) async throws -> Void

    public init(scope: String, version: String, reader: KnowledgeReader,
                selections: [LineSelection],
                checkScope: @escaping @Sendable (String, String) async throws -> Void) throws {
        guard !scope.isEmpty, !version.isEmpty, !selections.isEmpty else {
            throw SelectionIssue.invalidList
        }
        self.scope = scope
        self.version = version
        self.reader = reader
        self.selections = selections
        self.checkScope = checkScope
    }

    /// Re-open a single already-authorized selection, never a caller-supplied path.
    package func currentItem(_ key: String, for purpose: EvidenceUse) async throws -> Entry {
        guard key.first == "P", let number = Int(key.dropFirst()), number > 0,
              number <= selections.count, key == "P\(number)" else {
            throw SelectionIssue.unknownChoice
        }
        try Task.checkCancellation()
        try await checkScope(scope, version)
        try Task.checkCancellation()
        let value = try await reader.read(selections[number - 1], for: purpose)
        try await checkScope(scope, version)
        try Task.checkCancellation()
        return Entry(key: key, citation: value)
    }

    public func current(for purpose: EvidenceUse) async throws -> [Entry] {
        try Task.checkCancellation()
        try await checkScope(scope, version)
        var entries: [Entry] = []
        for (position, selection) in selections.enumerated() {
            let citation = try await reader.read(selection, for: purpose)
            entries.append(Entry(key: "P\(position + 1)", citation: citation))
        }
        try await checkScope(scope, version)
        try Task.checkCancellation()
        return entries
    }
}

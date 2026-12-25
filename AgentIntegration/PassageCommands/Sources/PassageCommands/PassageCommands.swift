import AMAFlow
import CommandPlans
import Foundation
import KnowledgeCitations
import KnowledgeWorkspace

/// The host supplies labels explicitly approved for display to a selector.
/// Document paths, anchor snippets and excerpts are never needed for selection.
public struct PassageOption: Sendable {
    public let publicLabel: String
    public let lines: LineSelection

    public init(publicLabel: String, lines: LineSelection) {
        self.publicLabel = publicLabel
        self.lines = lines
    }
}

public enum PassageIssue: Error, Sendable {
    case invalidOptions, foreignChoice, declined
}

/// A one-purpose read. Recreate this value for each new menu revision.
/// The confirm callback belongs to the trusted host and sees the true selection.
public struct PassageCommands: Sendable {
    private let items: [PassageOption]
    private let menu: CommandMenu
    private let reader: KnowledgeReader
    private let checkMenu: @Sendable () async throws -> Void

    public init(
        items: [PassageOption], reader: KnowledgeReader,
        checkMenu: @escaping @Sendable () async throws -> Void
    ) throws {
        guard (1...32).contains(items.count),
              Set(items.map(\.publicLabel)).count == items.count,
              items.allSatisfy({ !$0.publicLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { throw PassageIssue.invalidOptions }
        let session = UUID().uuidString.lowercased()
        let empty = try AMAFlowJSONSchema.object(properties: [:], additionalProperties: false)
        let commands = try items.enumerated().map { offset, item in
            let name = "read_\(offset + 1)"
            let scope = try AMAFlowScope(capability: "passage.read", resourceIDs: [session + "." + name])
            let action = try AMAFlowActionDescriptor(
                tool: name, version: "1.0.0", catalogVersion: "1.0.0",
                inputSchema: empty, scope: scope, scopePolicy: .exact, effect: .readOnly)
            return try CommandOption(descriptor: action, scope: scope, summary: item.publicLabel)
        }
        self.items = items
        self.menu = try CommandMenu(commands)
        self.reader = reader
        self.checkMenu = checkMenu
    }

    /// The selector returns an untrusted choice. It cannot supply file paths,
    /// line numbers, a different effect or executable code. A denial reads nothing.
    public func open(
        select: @Sendable (CommandMenu) async throws -> Choice?,
        confirm: @Sendable (PassageOption, AMAFlowProgramCandidate) async throws -> Bool
    ) async throws -> LinkedCitation? {
        try await checkMenu()
        try Task.checkCancellation()
        guard let choice = try await select(menu) else { return nil }
        try Task.checkCancellation()
        try await checkMenu()
        guard let index = menu.options.firstIndex(where: {
            $0.descriptor == choice.option.descriptor && $0.scope == choice.option.scope
                && $0.summary.utf8.elementsEqual(choice.option.summary.utf8)
        }) else { throw PassageIssue.foreignChoice }
        let item = items[index]
        let program = try choice.preview(programID: "readPassage") { option, arguments in
            option.descriptor.effect == .readOnly && option.scope == menu.options[index].scope
                && arguments == .object([:])
        }
        guard try await confirm(item, program) else { throw PassageIssue.declined }
        try await checkMenu()
        try Task.checkCancellation()
        let citation = try await reader.read(item.lines, for: .display)
        try await checkMenu()
        try Task.checkCancellation()
        return citation
    }
}

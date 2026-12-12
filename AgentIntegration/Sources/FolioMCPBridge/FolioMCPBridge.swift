import Foundation
import FolioCore
import MCP

/// The same command catalogue over MCP; starting a transport remains the host's decision.
@MainActor public enum FolioMCPBridge {
  public static func server(for service: any FolioCommandService) throws -> MCPServer {
    let catalog = try service.descriptors.map { descriptor in
      guard let schema = try MCPJSONValue.parse(descriptor.inputSchemaJSON).objectValue,
        let output = try MCPJSONValue.parse(descriptor.outputSchemaJSON).objectValue else {
        throw MCPRPCError.internalError
      }
      return try MCPTool(name: descriptor.name, description: descriptor.description, inputSchema: schema, outputSchema: output,
        annotations: ["readOnlyHint": .bool(descriptor.readOnly), "destructiveHint": .bool(descriptor.destructive),
          "openWorldHint": .bool(false)])
    }.sorted { $0.name < $1.name }
    let byName = Dictionary(uniqueKeysWithValues: catalog.map { ($0.name, $0) })
    var builder = try MCPServerBuilder(
      implementation: try MCPImplementation(name: "FolioMCP", version: "0.7.1"),
      instructions: "Use the command catalogue to read before editing. Prepare an exact plan and execute only the user's authorized change. Observe uncertain operations without repeating a write. File and artifact IDs are host-scoped grants, not filesystem paths.")
    builder.setToolResolver { name, _ in byName[name] }
    try builder.register(MCPStandardMethods.listTools) { parameters, _ in
      guard parameters.cursor == nil else { throw MCPRPCError.invalidParams }
      return MCPListToolsResult(tools: catalog)
    }
    try builder.register(MCPStandardMethods.callTool) { parameters, _ in
      guard parameters.requestState == nil, parameters.inputResponses.isEmpty else { throw MCPRPCError.invalidParams }
      let arguments = String(decoding: try MCPJSONValue.object(parameters.arguments).encoded(), as: UTF8.self)
      // Cancellation propagates to the SDK; a lost response never undoes a source commit.
      let result = try await service.call(parameters.name, argumentsJSON: arguments)
      return try MCPCallToolResult(content: [.text(MCPTextContent(text: result.json))],
        structuredContent: MCPJSONValue.parse(result.json), isError: result.isError)
    }
    return try builder.build()
  }
}

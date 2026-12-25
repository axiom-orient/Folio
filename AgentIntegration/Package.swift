// swift-tools-version: 6.3
import PackageDescription
import Foundation

var products: [Product] = [
  .library(name: "FolioMCPBridge", targets: ["FolioMCPBridge"]),
  .library(name: "FolioMCPConnection", targets: ["FolioMCPConnection"]),
  .library(name: "FolioMCPAppUI", targets: ["FolioMCPAppUI"]),
]
var targets: [Target] = [
  .target(name: "FolioMCPBridge", dependencies: [
    .product(name: "FolioCore", package: "Folio"), .product(name: "MCP", package: "swiftmcp"),
  ]),
  .target(name: "FolioMCPConnection", dependencies: [
    .product(name: "MCP", package: "swiftmcp"), .product(name: "MCPStdioServer", package: "swiftmcp"),
  ]),
  .target(name: "FolioMCPAppUI", dependencies: [
    "FolioMCPBridge", "FolioMCPConnection", .product(name: "FolioCore", package: "Folio"),
    .product(name: "FolioUI", package: "Folio"), .product(name: "FolioOCR", package: "Folio"),
  ]),
]
#if os(macOS)
products += [.executable(name: "FolioMCP", targets: ["FolioMCP"]), .executable(name: "FolioCLI", targets: ["FolioCLI"])]
targets += [
  .target(name: "FolioAgentHost", dependencies: [
    .product(name: "FolioCore", package: "Folio"), .product(name: "FolioOCR", package: "Folio"),
    .product(name: "FolioSemanticModels", package: "Folio"),
  ]),
  .executableTarget(name: "FolioMCP", dependencies: [
    "FolioAgentHost", "FolioMCPBridge", "FolioMCPConnection", .product(name: "MCPStdioServer", package: "swiftmcp"),
  ]),
  .executableTarget(name: "FolioCLI", dependencies: [
    "FolioAgentHost", .product(name: "FolioCore", package: "Folio"), .product(name: "FolioKnowledge", package: "Folio"),
  ]),
  .testTarget(name: "FolioMCPTests", dependencies: [
    "FolioMCP", "FolioCLI", "FolioAgentHost", "FolioMCPBridge", "FolioMCPConnection", .product(name: "FolioCore", package: "Folio"),
    .product(name: "MCP", package: "swiftmcp"), .product(name: "MCPStdioClient", package: "swiftmcp"),
  ]),
  .testTarget(name: "FolioMCPConnectionTests", dependencies: [
    "FolioMCPConnection", .product(name: "MCP", package: "swiftmcp"),
  ]),
]
#endif

// Standalone Folio builds keep manual lookup, editing and inference without a sibling checkout.
let direct = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .appendingPathComponent("../../runo/Knowledge/FolioReadingAgent/Sources/FolioReadingAgent/FolioReadingAgent.swift")
let withRuno = FileManager.default.fileExists(atPath: direct.standardizedFileURL.path)
products.append(.library(name: "FolioReadingIntegration", targets: ["FolioReadingIntegration"]))
targets.append(.target(name: "FolioReadingIntegration", dependencies: [
  .product(name: "FolioUI", package: "Folio"),
  .product(name: "FolioKnowledge", package: "Folio"), .product(name: "FolioKnowledgeApple", package: "Folio")
] + (withRuno ? [.product(name: "FolioReadingAgent", package: "FolioReadingAgent")] : [])))

let package = Package(
  name: "FolioAgentIntegration", platforms: [.macOS("27.0"), .iOS(.v17)],
  products: products,
  dependencies: [
    .package(name: "Folio", path: ".."),
    .package(url: "https://github.com/axiom-orient/swiftMcp.git", exact: "0.4.4"),
  ] + (withRuno ? [.package(name: "FolioReadingAgent", path: "../../runo/Knowledge/FolioReadingAgent")] : []),
  targets: targets, swiftLanguageModes: [.v6]
)

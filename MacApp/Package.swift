// swift-tools-version: 6.3
import PackageDescription

// Development application composition. This graph is not a dependency of the SDK.
let package = Package(name: "FolioMacApplication", platforms: [.macOS("27.0")],
  products: [.executable(name: "FolioMac", targets: ["FolioMac"])],
  dependencies: [.package(name: "Folio", path: ".."), .package(path: "../MacIntegration"), .package(path: "../AgentIntegration")],
  targets: [.executableTarget(name: "FolioMac", dependencies: [
    .product(name: "FolioUI", package: "Folio"),
    .product(name: "FolioSemanticModels", package: "Folio"),
    .product(name: "FolioProvider", package: "MacIntegration"),
    .product(name: "FolioMCPAppUI", package: "AgentIntegration"),
  ])], swiftLanguageModes: [.v6])

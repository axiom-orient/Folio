// swift-tools-version: 6.3
import PackageDescription

let package = Package(
  name: "FolioOntology",
  platforms: [.macOS(.v13), .iOS(.v16)],
  products: [.library(name: "FolioOntology", targets: ["FolioOntology"])],
  targets: [
    .target(name: "FolioOntology"),
    .testTarget(name: "FolioOntologyTests", dependencies: ["FolioOntology"]),
  ]
)

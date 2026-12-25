// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "KnowledgeSelection",
    platforms: [.iOS(.v17), .macOS("27.0")],
    products: [
        .library(name: "ReadingList", targets: ["ReadingList"]),
        .library(name: "KnowledgeByText", targets: ["KnowledgeByText"]),
        .library(name: "KnowledgeExtraction", targets: ["KnowledgeExtraction"]),
        .library(name: "KnowledgeByVector", targets: ["KnowledgeByVector"])
    ],
    dependencies: [
        .package(name: "Folio", path: "../.."),
        .package(name: "Knowledge", path: "../Knowledge"),
        .package(name: "LocalModels", path: "../../../runo/Model/LocalModels"),
        .package(name: "ScopedSearch", path: "../../../runo/Model/ScopedSearch"),
        .package(name: "EmbeddingCore", path: "../../../runo/Model/EmbeddingCore")
    ],
    targets: [
        .target(name: "ReadingList", dependencies: [
            .product(name: "KnowledgeCitations", package: "Knowledge"),
            .product(name: "KnowledgeWorkspace", package: "Knowledge")
        ]),
        .target(name: "KnowledgeByText", dependencies: [
            "ReadingList",
            .product(name: "KnowledgeCitations", package: "Knowledge"),
            .product(name: "KnowledgeWorkspace", package: "Knowledge"),
            .product(name: "LocalModels", package: "LocalModels"),
            .product(name: "LocalTextContract", package: "LocalModels")
        ]),
        .target(name: "KnowledgeExtraction", dependencies: [
            .product(name: "FolioKnowledgeApple", package: "Folio"),
            .product(name: "LocalModels", package: "LocalModels"),
            .product(name: "LocalTextContract", package: "LocalModels")
        ]),
        .target(name: "KnowledgeByVector", dependencies: [
            "ReadingList",
            .product(name: "KnowledgeCitations", package: "Knowledge"),
            .product(name: "KnowledgeWorkspace", package: "Knowledge"),
            .product(name: "ScopedSearch", package: "ScopedSearch"),
            .product(name: "EmbeddingCore", package: "EmbeddingCore")
        ])
    ]
)

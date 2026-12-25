// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "Knowledge",
    platforms: [.iOS(.v17), .macOS("27.0")],
    products: [
        .library(name: "KnowledgeCitations", targets: ["KnowledgeCitations"]),
        .library(name: "KnowledgeWorkspace", targets: ["KnowledgeWorkspace"]),
        .library(name: "KnowledgeDrafts", targets: ["KnowledgeDrafts"]),
        .library(name: "KnowledgeAdoption", targets: ["KnowledgeAdoption"])
    ],
    dependencies: [
        // This PageIndex and Folio both pin swift-markdown 0.9.0.
        .package(name: "PageIndex", path: "../../../runo/Knowledge/ASK/Packages/PageIndex"),
        .package(name: "EvidenceIndex", path: "../../../runo/Knowledge/ASK/Packages/EvidenceIndex"),
        .package(name: "Folio", path: "../.."),
        .package(name: "ReceiptReview", path: "../../../../repoAgent/AMA/Packages/ReceiptReview")
    ],
    targets: [
        .target(name: "KnowledgeCitations", dependencies: [
            .product(name: "PageIndex", package: "PageIndex"),
            .product(name: "FolioKnowledge", package: "Folio")
        ]),
        .target(name: "KnowledgeWorkspace", dependencies: [
            "KnowledgeCitations",
            .product(name: "EvidenceIndex", package: "EvidenceIndex"),
            .product(name: "PageIndex", package: "PageIndex"),
            .product(name: "FolioKnowledge", package: "Folio"),
            .product(name: "FolioKnowledgeApple", package: "Folio")
        ]),
        .target(name: "KnowledgeDrafts", dependencies: [
            "KnowledgeWorkspace", "KnowledgeCitations",
            .product(name: "FolioKnowledge", package: "Folio"),
            .product(name: "FolioKnowledgeApple", package: "Folio")
        ]),
        .target(name: "KnowledgeAdoption", dependencies: [
            "KnowledgeDrafts", "KnowledgeWorkspace", "KnowledgeCitations",
            .product(name: "ReceiptReview", package: "ReceiptReview"),
            .product(name: "FolioKnowledge", package: "Folio"),
            .product(name: "FolioKnowledgeApple", package: "Folio")
        ]),
        .testTarget(name: "KnowledgeCitationTests", dependencies: [
            "KnowledgeCitations",
            .product(name: "PageIndex", package: "PageIndex")
        ])
    ]
)

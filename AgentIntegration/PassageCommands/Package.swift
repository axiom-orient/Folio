// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "PassageCommands",
    platforms: [.iOS(.v17), .macOS("27.0")],
    products: [.library(name: "PassageCommands", targets: ["PassageCommands"])],
    dependencies: [
        .package(name: "CommandPlans", path: "../../../../repoAgent/AMA/Packages/CommandPlans"),
        .package(name: "Knowledge", path: "../Knowledge"),
        .package(name: "AMAFlow", path: "../../../../repoAgent/AMA/Packages/AMAFlow")
    ],
    targets: [
        .target(name: "PassageCommands", dependencies: [
            .product(name: "CommandPlans", package: "CommandPlans"),
            .product(name: "KnowledgeCitations", package: "Knowledge"),
            .product(name: "KnowledgeWorkspace", package: "Knowledge"),
            .product(name: "AMAFlow", package: "AMAFlow")
        ])
    ]
)

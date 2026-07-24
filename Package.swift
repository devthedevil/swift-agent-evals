// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentEval",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "AgentEval", targets: ["AgentEval"]),
        .executable(name: "agenteval", targets: ["AgentEvalCLI"]),
    ],
    targets: [
        .target(name: "AgentEval"),
        .executableTarget(
            name: "AgentEvalCLI",
            dependencies: ["AgentEval"],
            path: "Sources/CLI",
            resources: [.copy("Datasets")]
        ),
        .testTarget(
            name: "AgentEvalTests",
            dependencies: ["AgentEval"]
        ),
    ]
)

// swift-tools-version:5.9
//
// chimeraNODE: a node-graph spreadsheet for people and local AI agents.
//
//   NodeCore         the board model, formulas, auto-layout and the command set (Foundation only)
//   NodeRender       draws boards with AppKit: the canvas, PNG export and text measurement
//   ChimeraNodeApp   the native macOS app (AppKit + SwiftUI), with the local agent server
//   NodeCLI          `chimeranode`: the command line and MCP server agents use
//
// Build the app with scripts/build-app.sh; it lands in dist/chimeraNODE.app.
import PackageDescription

let package = Package(
    name: "chimeraNODE",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ChimeraNodeApp", targets: ["ChimeraNodeApp"]),
        .executable(name: "chimeranode", targets: ["NodeCLI"]),
        .library(name: "NodeCore", targets: ["NodeCore"]),
    ],
    targets: [
        .target(name: "NodeCore"),
        .target(name: "NodeRender", dependencies: ["NodeCore"]),
        .executableTarget(name: "ChimeraNodeApp", dependencies: ["NodeCore", "NodeRender"]),
        .executableTarget(name: "NodeCLI", dependencies: ["NodeCore", "NodeRender"]),
        .testTarget(name: "NodeCoreTests", dependencies: ["NodeCore"]),
    ]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "troca",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "troca", path: "Sources/troca")]
)

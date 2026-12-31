// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "LaunchHub", platforms: [.macOS(.v26)], products: [.executable(name: "LaunchHub", targets: ["LaunchHub"])], targets: [.executableTarget(name: "LaunchHub", path: "Sources", swiftSettings: [.swiftLanguageMode(.v5)])])

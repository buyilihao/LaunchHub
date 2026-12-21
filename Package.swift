// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Back2Launch", platforms: [.macOS(.v14)], products: [.executable(name: "Back2Launch", targets: ["Back2Launch"])], targets: [.executableTarget(name: "Back2Launch", path: "Sources", swiftSettings: [.swiftLanguageMode(.v5)])])

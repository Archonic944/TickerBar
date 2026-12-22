// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "TickerBar", platforms: [.macOS(.v14)], products: [.executable(name: "TickerBar", targets: ["TickerBar"])], targets: [.executableTarget(name: "TickerBar"), .testTarget(name: "TickerBarTests", dependencies: ["TickerBar"], resources: [.process("Fixtures")])], swiftLanguageModes: [.v5])

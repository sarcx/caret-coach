// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "CorrectionEngine",
  platforms: [.macOS("26.0")],
  products: [
    .library(name: "CorrectionEngine", targets: ["CorrectionEngine"]),
    .executable(name: "fixtures", targets: ["FixtureRunner"]),
    .executable(name: "probe", targets: ["Probe"]),
  ],
  targets: [
    .target(name: "CorrectionEngine"),
    .executableTarget(name: "FixtureRunner", dependencies: ["CorrectionEngine"]),
    .executableTarget(name: "Probe"),
  ]
)

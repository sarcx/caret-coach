// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "CaretCoach",
  platforms: [.macOS("26.0")],
  dependencies: [
    .package(path: "../engine"),
  ],
  targets: [
    .executableTarget(
      name: "CaretCoach",
      dependencies: [.product(name: "CorrectionEngine", package: "engine")]),
  ]
)

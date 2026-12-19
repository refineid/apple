// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

// swift-tools-version: 6.4

// HardwareHarness: macOS-only developer CLI for exercising CardCore against
// physical FINEID and Estonian eID cards across contact and desktop NFC
// readers with zero PII and zero credential logging. Never ships in the app.
import PackageDescription

private let warningsAsErrors: [SwiftSetting] = [
  .treatAllWarnings(as: .error)
]

private let package = Package(
  name: "HardwareHarness",
  platforms: [
    .macOS("26.0")
  ],
  products: [
    .executable(name: "refineid-hw", targets: ["RefineIdHardwareCLI"]),
    .library(name: "HardwareHarnessLib", targets: ["HardwareHarnessLib"]),
  ],
  dependencies: [
    .package(path: "../CardCore")
  ],
  targets: [
    .target(
      name: "HardwareHarnessLib",
      dependencies: [
        .product(name: "CardCore", package: "CardCore")
      ],
      swiftSettings: warningsAsErrors,
      linkerSettings: [
        .linkedFramework("CryptoTokenKit"),
        .linkedFramework("Security"),
      ]),
    .executableTarget(
      name: "RefineIdHardwareCLI",
      dependencies: [
        "HardwareHarnessLib",
        .product(name: "CardCore", package: "CardCore"),
      ],
      swiftSettings: warningsAsErrors,
      linkerSettings: [
        .linkedFramework("CryptoTokenKit"),
        .linkedFramework("Security"),
      ]),
    .testTarget(
      name: "HardwareHarnessTests",
      dependencies: [
        "HardwareHarnessLib",
        .product(name: "CardCore", package: "CardCore"),
      ],
      swiftSettings: warningsAsErrors),
  ],
  swiftLanguageModes: [.v6]
)

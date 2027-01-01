# RefineID for Apple platforms

RefineID makes Finnish FINEID (citizen and organizational) and Estonian
(EstEID 2018 and 2025) identity cards usable through Apple platform
security frameworks.

## App Store

Available on the [Apple App Store](https://apps.apple.com/fi/app/refineid/id6796444289).

## Capabilities

### macOS

- Universal macOS 26.0 build (`arm64` + `x86_64`) for Apple Silicon and Intel
  Macs.
- Contact USB smart-card readers for CryptoTokenKit authentication, card
  activation, PIN management (PIN 1, PIN 2, PUK unblock), and local PDF
  (PAdES) and container (ASiC-E) signing.
- Bundled Safari Web eID extension for Estonian ID card authentication
  (development installs also register Chrome and Firefox Web eID).

### iPhone and iPad

- Built-in NFC on iPhone and USB-C smart-card readers on iPhone and iPad for
  CryptoTokenKit authentication, Safari Web eID, card activation, PIN
  management, qualified document signing (with visible PDF stamps and a
  configurable timestamp authority), signed document verification, and RAPP
  remote-card use (iPhone custodian, iPad requester).
- Universal iOS/iPadOS 26.0 build (`TARGETED_DEVICE_FAMILY = 1,2`); NFC
  availability is detected at runtime (see [iOS design](Documentation/design/ios.md)).

### Architecture

The card and RAPP engines are pure-Swift implementations in
[CardCore](CardCore/Package.swift), verified against conformance vectors
shared with `refineid/core` (the Apple apps do not bind to Rust). Platform
build flags are defined in [Features.xcconfig](Config/Features.xcconfig) and
[feature-gates.md](Documentation/feature-gates.md). Design documents live in
`Documentation/design/`:

- [Electronic signatures (signing & verification)](Documentation/design/electronic-signatures.md)
- [Remote Access (RAPP)](Documentation/design/rapp.md)
- [macOS](Documentation/design/macos.md)
- [iOS and iPadOS](Documentation/design/ios.md)
- [PIN codes and credentials](Documentation/design/pin-and-credentials.md)
- [Network contract](Documentation/design/network-contract.md)
- [Interface design](Documentation/design/ui.md)
- [Before a UX redesign](Documentation/design/ux-redesign.md)
- [Platform deployment floor](Documentation/design/platform-floor.md)
- [Local card transports](Documentation/card-transports.md)

## Development

Requires macOS 26 and an Xcode toolchain supporting Swift 6.4 (matching
[CardCore](CardCore/Package.swift) and
[PKCS11Bridge](PKCS11Bridge/Package.swift)), plus an iPhone simulator runtime
for cross-platform tests. The scripts and Git hooks target Python 3.15.
Full quality gates also use SwiftLint, Ruff, mypy, Node.js, and JDK 17+
for DSS signature validation.

To keep development installs and test data off your everyday Mac, follow
[Build in a macOS virtual machine](Documentation/process/macos-vm.md).

Enable the tracked git hooks once per clone:

```sh
git config core.hooksPath Scripts/githooks
```

Run Swift package tests with disposable, worktree-specific build products.
The [VM guide](Documentation/process/macos-vm.md#keep-build-products-temporary)
also covers Xcode and development installs.

```sh
spm=$(python3 -B Scripts/BuildPaths.py spm)
swift test --package-path CardCore --scratch-path "$spm/CardCore"
swift test --package-path PKCS11Bridge --scratch-path "$spm/PKCS11Bridge"
```

See [testing-strategy.md](Documentation/testing-strategy.md) for
`Scripts/test.py` gates and the separate UI-test workflow.

Signed builds and development installs go through the
[release manager](Scripts/apple-app-store-connect-release-manager.swift):

```sh
Scripts/apple-app-store-connect-release-manager.swift install-devices
Scripts/apple-app-store-connect-release-manager.swift install-macos
Scripts/apple-app-store-connect-release-manager.swift install-ios
```

See [release-runbook.md](Documentation/release-runbook.md) for credentials,
candidate inspection, and distribution.

### Icon artwork

Run these commands from the repository root on macOS. The first regenerates
the three tracked Icon Composer files, preserving unrelated files in the
bundle. The second writes solid and gradient PNGs and a standalone SVG
of the solid version under the selected output root in `Metadata/slack`. Both
use the same card and contact geometry.

```sh
Scripts/generate-icon.swift .
Scripts/generate-icon.swift --slack build
swift Scripts/TestArtwork.swift
```

The check uses temporary files and compares the generated app icon with
the committed layers. It also checks the placement of the chip in both
workspace PNGs and the rendered SVG.

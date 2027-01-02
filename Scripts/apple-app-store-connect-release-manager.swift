#!/usr/bin/env swift
// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0
//
// Drive the complete Apple release lifecycle in the language this project
// is written in and with no shell release entry points.
//
// Local commands archive, inspect, export, and optionally upload a candidate.
// The remaining web-UI steps are JSON-over-HTTP calls, and doing them by hand
// leaves no record of what was done. This composes all of them into named
// commands. CryptoKit signs the ES256 token from the
// .p8 (which is a P-256 key), URLSession makes the calls, and
// JSONSerialization reads and writes the bodies, so there is no Ruby,
// no Python, and nothing to install. The app is known by its bundle id
// and nothing secret; the key and issuer ids come from the environment
// or from ~/.appstoreconnect/env.
//
// Idempotent by design: ensure-version finds an existing version before
// creating one, and metadata updates a locale that is present rather
// than duplicating it.
//
// It is also the only way Apple builds are signed and installed during
// development: install-devices, install-macos, install-ios,
// install-nfc-timing, install-pkcs11 and stamp replace every former shell
// install script.
//
// Usage:
//   apple-app-store-connect-release-manager.swift install-devices [options]
//   apple-app-store-connect-release-manager.swift install-macos [--check]
//   apple-app-store-connect-release-manager.swift purge-stale-registrations [--dry-run]
//   apple-app-store-connect-release-manager.swift install-ios [<device>]
//   apple-app-store-connect-release-manager.swift install-nfc-timing [<device>]
//   apple-app-store-connect-release-manager.swift install-pkcs11 [--check]
//   apple-app-store-connect-release-manager.swift stamp [--dry-run | --tag <channel>]
//   apple-app-store-connect-release-manager.swift capture-screenshots
//       [--platform macos|ios|ipad|all] [--locale fi|en-US|sv|all]
//       Captures every App Store screen from a demonstration launch and composes
//       them under the checkout's temporary cache directory. See Metadata/screenshots/README.md.
//   apple-app-store-connect-release-manager.swift get <path>
//   apple-app-store-connect-release-manager.swift api <METHOD> <path> [json|-]
//   apple-app-store-connect-release-manager.swift app-id
//   apple-app-store-connect-release-manager.swift state
//   apple-app-store-connect-release-manager.swift builds <ios|macos>
//   apple-app-store-connect-release-manager.swift version <ios|macos> <versionString>
//   apple-app-store-connect-release-manager.swift what-to-test <ios|macos> <versionString> <build>
//   apple-app-store-connect-release-manager.swift distribute <ios|macos> [group [build-id]]
//   apple-app-store-connect-release-manager.swift add-tester <email> [group]
//   apple-app-store-connect-release-manager.swift invite <email>
//   apple-app-store-connect-release-manager.swift ensure-version <ios|macos> <versionString>
//   apple-app-store-connect-release-manager.swift attach-build <ios|macos> <versionString> <build>
//   apple-app-store-connect-release-manager.swift metadata <ios|macos> <versionString>
//   apple-app-store-connect-release-manager.swift app-info
//   apple-app-store-connect-release-manager.swift review-contact <ios|macos> <versionString>
//   apple-app-store-connect-release-manager.swift screenshots <ios|macos> <versionString>
//       Updates App Store version assets. TestFlight invitations use screenshots
//       from the latest approved version in Ready for Distribution.
//       See Documentation/release-runbook.md for screenshot visibility rules.
//   apple-app-store-connect-release-manager.swift asset-library
//       Lists every image and video the app's asset library holds with the
//       placements that still show it, so unused assets can be told apart.
//   apple-app-store-connect-release-manager.swift prune-assets [--dry-run]
//       Unplaces assets from versions the store has left behind, then deletes
//       the assets that leaves unplaced.
//   apple-app-store-connect-release-manager.swift beta-info
//   apple-app-store-connect-release-manager.swift age-rating
//   apple-app-store-connect-release-manager.swift export-compliance <ios|macos>
//   apple-app-store-connect-release-manager.swift pricing
//   apple-app-store-connect-release-manager.swift submissions
//   apple-app-store-connect-release-manager.swift submit <ios|macos> <versionString>

import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Local release engineering

private struct ReleaseProcessResult {
  let status: Int32
  let stdout: String
  let stderr: String

  var combinedOutput: String {
    [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
  }
}

private func releaseFail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
  _ = releaseRestoreStamp()
  exit(1)
}

private func releaseNote(_ message: String) {
  print("  ok: \(message)")
}

/// Drain a child pipe while the process runs.
///
/// A command can exit while a descendant retains a writer. Dispatch I/O
/// lets the caller cancel a pending read without leaving a blocked thread.
private final class ReleasePipeBytes: @unchecked Sendable {
  private let lock = NSLock()
  private var bytes = Data()
  private var readFailed = false
  private let channel: DispatchIO?

  init(_ pipe: Pipe?, readers: DispatchGroup) {
    guard let input = pipe?.fileHandleForReading else {
      channel = nil
      return
    }
    let queue = DispatchQueue.global()
    let stream = DispatchIO(type: .stream, fileDescriptor: input.fileDescriptor, queue: queue) {
      _ in
      try? input.close()
    }
    channel = stream
    readers.enter()
    stream.read(offset: 0, length: .max, queue: queue) { done, block, error in
      self.lock.withLock {
        if let block { self.bytes.append(contentsOf: block) }
        if error != 0 { self.readFailed = true }
      }
      if done { readers.leave() }
    }
  }

  func cancel() { channel?.close(flags: .stop) }

  func load() throws -> Data {
    try lock.withLock {
      if readFailed { throw ReleaseCommandError.readFailed }
      return bytes
    }
  }
}

@discardableResult
private func releaseRun(
  _ executable: String,
  _ arguments: [String],
  currentDirectory: URL? = nil,
  capture: Bool = false,
  allowFailure: Bool = false
) -> ReleaseProcessResult {
  let result: ReleaseProcessResult
  do {
    result = try releaseExecute(
      executable, arguments, currentDirectory: currentDirectory, capture: capture)
  } catch {
    releaseFail("could not run \(executable): \(error.localizedDescription)")
  }
  if result.status != 0 && !allowFailure {
    let command = ([executable] + arguments).joined(separator: " ")
    let detail = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    releaseFail(
      detail.isEmpty ? "command failed: \(command)" : "command failed: \(command)\n\(detail)")
  }
  return result
}

private enum ReleaseCommandError: Error {
  case readFailed
  case timedOut
}

/// Callers that own resources can unwind before reporting a launch failure.
private func releaseExecute(
  _ executable: String, _ arguments: [String], currentDirectory: URL?, capture: Bool,
  deadline: DispatchTime = .distantFuture
) throws -> ReleaseProcessResult {
  guard DispatchTime.now() < deadline else { throw ReleaseCommandError.timedOut }
  let process = Process()
  let finished = DispatchSemaphore(value: 0)
  process.terminationHandler = { _ in finished.signal() }
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  process.currentDirectoryURL = currentDirectory

  let stdoutPipe = capture ? Pipe() : nil
  let stderrPipe = capture ? Pipe() : nil
  if let stdoutPipe { process.standardOutput = stdoutPipe }
  if let stderrPipe { process.standardError = stderrPipe }

  try process.run()

  let readers = DispatchGroup()
  let stdoutBytes = ReleasePipeBytes(stdoutPipe, readers: readers)
  let stderrBytes = ReleasePipeBytes(stderrPipe, readers: readers)
  defer {
    stdoutBytes.cancel()
    stderrBytes.cancel()
  }
  guard finished.wait(timeout: deadline) == .success else {
    // This Process belongs to this invocation. Do not select by command name.
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    throw ReleaseCommandError.timedOut
  }
  // Descendants can hold a pipe open after the direct child has exited.
  guard readers.wait(timeout: deadline) == .success, DispatchTime.now() < deadline else {
    throw ReleaseCommandError.timedOut
  }
  let stdoutData = try stdoutBytes.load()
  let stderrData = try stderrBytes.load()

  return ReleaseProcessResult(
    status: process.terminationStatus,
    stdout: String(decoding: stdoutData, as: UTF8.self),
    stderr: String(decoding: stderrData, as: UTF8.self)
  )
}

private let releaseFileManager = FileManager.default
private let releaseRepositoryRoot = URL(fileURLWithPath: #filePath)
  .resolvingSymlinksInPath()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
private let releaseTemporaryBuildRoot: URL = {
  // Match BuildPaths.worktree_cache, including when a checkout is reached via a symlink.
  var directory = stat()
  guard stat(releaseRepositoryRoot.path, &directory) == 0 else {
    releaseFail("cannot identify the development checkout")
  }
  return releaseFileManager.temporaryDirectory
    .appendingPathComponent("refineid-apple-cache-\(getuid())")
    .appendingPathComponent("\(directory.st_dev)-\(directory.st_ino)")
}()
private let releaseTestFlightBuildRoot = releaseTemporaryBuildRoot.appendingPathComponent(
  "testflight")
private let bundleID = "fi.refineid.ReFineID"

// What this file is called, read from how it was invoked so a rename
// cannot leave a message naming something that no longer exists.
private let toolName = URL(fileURLWithPath: CommandLine.arguments.first ?? "release")
  .deletingPathExtension()
  .lastPathComponent

private func releaseIsDirectory(_ url: URL) -> Bool {
  var isDirectory: ObjCBool = false
  return releaseFileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
    && isDirectory.boolValue
}

private func releaseDescendants(of root: URL) -> [URL] {
  guard
    let enumerator = releaseFileManager.enumerator(
      at: root,
      includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
      options: [],
      errorHandler: { url, error in
        releaseFail("could not inspect \(url.path): \(error.localizedDescription)")
      }
    )
  else {
    releaseFail("could not enumerate \(root.path)")
  }

  var urls: [URL] = []
  while let url = enumerator.nextObject() as? URL {
    urls.append(url)
  }
  return urls
}

private func releasePlist(at url: URL) -> [String: Any] {
  do {
    let data = try Data(contentsOf: url)
    guard
      let plist = try PropertyListSerialization.propertyList(
        from: data,
        options: [],
        format: nil
      ) as? [String: Any]
    else {
      releaseFail("\(url.path) is not a dictionary property list")
    }
    return plist
  } catch {
    releaseFail("could not read \(url.path): \(error.localizedDescription)")
  }
}

/// Partial output from binary inspection must never reach the terminal.
private func releaseBinaryStrings(_ executable: URL) -> String {
  let output = releaseRun(
    "/usr/bin/strings", ["-a", executable.path], capture: true, allowFailure: true)
  return releaseBinaryInspectionOutput(output)
}

private func releaseBinaryInspectionOutput(_ output: ReleaseProcessResult) -> String {
  guard output.status == 0 else { releaseFail("binary string inspection failed") }
  return output.stdout
}

private struct ReleaseArchiveLayout {
  let platform: String
  let app: URL
  let appExecutable: URL
  let appPlist: URL
  let appResources: URL
  let plugins: URL
  let tokenBundle: URL
  let rappBundle: URL
  let discoveryBundle: URL
  let safariBundle: URL
  let tokenExecutable: URL
  let rappExecutable: URL
  let discoveryExecutable: URL
  let safariExecutable: URL
  let tokenPlist: URL
  let rappPlist: URL
  let discoveryPlist: URL
  let safariPlist: URL
  let expectedArchitectures: Set<String>
  let hasRapp: Bool
  let hasDiscovery: Bool
  let hasSafari: Bool
}

private func releaseArchiveLayout(at archive: URL) -> ReleaseArchiveLayout {
  let app =
    archive
    .appendingPathComponent("Products")
    .appendingPathComponent("Applications")
    .appendingPathComponent("RefineID.app")
  guard releaseIsDirectory(app) else {
    releaseFail("expected exactly \(app.path)")
  }

  let contents = app.appendingPathComponent("Contents")
  if releaseIsDirectory(contents) {
    let plugins = contents.appendingPathComponent("PlugIns")
    let tokenBundle = plugins.appendingPathComponent("RefineIDTokenExtension.appex")
    let rappBundle = plugins.appendingPathComponent("RefineIDRappTokenExtension.appex")
    let discoveryBundle = plugins.appendingPathComponent("RefineIDDiscoveryExtension.appex")
    let safariBundle = plugins.appendingPathComponent("RefineIDSafariExtension.appex")
    return ReleaseArchiveLayout(
      platform: "macOS",
      app: app,
      appExecutable: contents.appendingPathComponent("MacOS/RefineID"),
      appPlist: contents.appendingPathComponent("Info.plist"),
      appResources: contents.appendingPathComponent("Resources"),
      plugins: plugins,
      tokenBundle: tokenBundle,
      rappBundle: rappBundle,
      discoveryBundle: discoveryBundle,
      safariBundle: safariBundle,
      tokenExecutable: tokenBundle.appendingPathComponent("Contents/MacOS/RefineIDTokenExtension"),
      rappExecutable: rappBundle.appendingPathComponent(
        "Contents/MacOS/RefineIDRappTokenExtension"
      ),
      discoveryExecutable: discoveryBundle.appendingPathComponent(
        "Contents/MacOS/RefineIDDiscoveryExtension"
      ),
      safariExecutable: safariBundle.appendingPathComponent(
        "Contents/MacOS/RefineIDSafariExtension"
      ),
      tokenPlist: tokenBundle.appendingPathComponent("Contents/Info.plist"),
      rappPlist: rappBundle.appendingPathComponent("Contents/Info.plist"),
      discoveryPlist: discoveryBundle.appendingPathComponent("Contents/Info.plist"),
      safariPlist: safariBundle.appendingPathComponent("Contents/Info.plist"),
      expectedArchitectures: ["arm64", "x86_64"],
      hasRapp: true,
      hasDiscovery: false,
      hasSafari: true
    )
  }

  let plugins = app.appendingPathComponent("PlugIns")
  let tokenBundle = plugins.appendingPathComponent("RefineIDTokenExtension.appex")
  let rappBundle = plugins.appendingPathComponent("RefineIDRappTokenExtension.appex")
  let discoveryBundle = plugins.appendingPathComponent("RefineIDDiscoveryExtension.appex")
  let safariBundle = plugins.appendingPathComponent("RefineIDSafariExtension.appex")
  return ReleaseArchiveLayout(
    platform: "iOS",
    app: app,
    appExecutable: app.appendingPathComponent("RefineID"),
    appPlist: app.appendingPathComponent("Info.plist"),
    appResources: app,
    plugins: plugins,
    tokenBundle: tokenBundle,
    rappBundle: rappBundle,
    discoveryBundle: discoveryBundle,
    safariBundle: safariBundle,
    tokenExecutable: tokenBundle.appendingPathComponent("RefineIDTokenExtension"),
    rappExecutable: rappBundle.appendingPathComponent("RefineIDRappTokenExtension"),
    discoveryExecutable: discoveryBundle.appendingPathComponent("RefineIDDiscoveryExtension"),
    safariExecutable: safariBundle.appendingPathComponent("RefineIDSafariExtension"),
    tokenPlist: tokenBundle.appendingPathComponent("Info.plist"),
    rappPlist: rappBundle.appendingPathComponent("Info.plist"),
    discoveryPlist: discoveryBundle.appendingPathComponent("Info.plist"),
    safariPlist: safariBundle.appendingPathComponent("Info.plist"),
    expectedArchitectures: ["arm64"],
    // The first full version carries the remote card (owner decision
    // 2026-09-10) and the Safari Web eID extension for Mobile Safari, so an
    // iOS candidate carries the RAPP, discovery, and Safari extensions.
    hasRapp: true,
    hasDiscovery: true,
    hasSafari: true
  )
}

private func releaseEntitlements(of url: URL) -> [String: Any] {
  let result = releaseRun(
    "/usr/bin/codesign",
    ["-d", "--entitlements", "-", "--xml", url.path],
    capture: true,
    allowFailure: true
  )
  guard result.status == 0, !result.stdout.isEmpty else {
    releaseFail("\(url.path): no entitlements; the bundle is unsigned or unreadable")
  }
  do {
    guard
      let value = try PropertyListSerialization.propertyList(
        from: Data(result.stdout.utf8),
        options: [],
        format: nil
      ) as? [String: Any]
    else {
      releaseFail("\(url.path): entitlements are not a dictionary property list")
    }
    return value
  } catch {
    releaseFail("\(url.path): entitlements are not readable as a property list")
  }
}

private func releaseLinksBluetooth(_ binary: URL) -> Bool {
  let result = releaseRun("/usr/bin/otool", ["-L", binary.path], capture: true)
  return result.stdout.split(whereSeparator: \.isNewline).contains {
    $0.contains("CoreBluetooth")
  }
}

private func releaseTeamIdentifier(of url: URL) -> String {
  let result = releaseRun(
    "/usr/bin/codesign",
    ["-dv", url.path],
    capture: true,
    allowFailure: true
  )
  for line in result.combinedOutput.split(whereSeparator: \.isNewline)
  where line.hasPrefix("TeamIdentifier=") {
    return String(line.dropFirst("TeamIdentifier=".count))
  }
  releaseFail("could not read the team identifier from \(url.path)")
}

private func releaseHasAIDKey(_ plistURL: URL) -> Bool {
  let plist = releasePlist(at: plistURL)
  let extensionDictionary = plist["NSExtension"] as? [String: Any]
  let attributes = extensionDictionary?["NSExtensionAttributes"] as? [String: Any]
  return attributes?["com.apple.ctk.aid"] != nil
}

/// The release tool runs without linking CardCore.
///
/// Enforce the ISO 7816-5 octet limits used by ApplicationIdentifier.
private struct ReleaseApplicationIdentifier: Hashable {
  private static let registeredProviderBytes = 5
  private static let maximumBytes = 16
  let hex: String

  init?(_ value: String) {
    var digits = value.makeIterator()
    var bytes = 0
    while let high = digits.next() {
      guard let low = digits.next(), high.isASCII, high.isHexDigit, low.isASCII, low.isHexDigit,
        bytes < Self.maximumBytes
      else { return nil }
      bytes += 1
    }
    guard bytes >= Self.registeredProviderBytes else { return nil }
    hex = value.uppercased()
  }

  static func list(_ strings: [String]) -> Set<Self>? {
    var values: Set<Self> = []
    for string in strings {
      guard let identifier = Self(string), values.insert(identifier).inserted else { return nil }
    }
    return values.isEmpty ? nil : values
  }
}

private func releaseDiscoveryAIDs(_ plistURL: URL) -> Set<ReleaseApplicationIdentifier>? {
  let plist = releasePlist(at: plistURL)
  let extensionDictionary = plist["NSExtension"] as? [String: Any]
  let attributes = extensionDictionary?["NSExtensionAttributes"] as? [String: Any]
  if let aid = attributes?["com.apple.ctk.aid"] as? String {
    return ReleaseApplicationIdentifier.list([aid])
  }
  guard let aids = attributes?["com.apple.ctk.aid"] as? [String] else { return nil }
  return ReleaseApplicationIdentifier.list(aids)
}

private func releaseTokenExtensionConfiguration(
  at plistURL: URL
) -> (point: String, attributes: [String: Any]) {
  let plist = releasePlist(at: plistURL)
  guard let extensionDictionary = plist["NSExtension"] as? [String: Any],
    let point = extensionDictionary["NSExtensionPointIdentifier"] as? String,
    let attributes = extensionDictionary["NSExtensionAttributes"] as? [String: Any]
  else {
    releaseFail("\(plistURL.path): incomplete NSExtension configuration")
  }
  return (point, attributes)
}

private func releaseSafariExtensionConfigurationIsValid(in plist: [String: Any]) -> Bool {
  guard let configuration = plist["NSExtension"] as? [String: Any],
    configuration["NSExtensionPointIdentifier"] as? String == "com.apple.Safari.web-extension",
    configuration["NSExtensionPrincipalClass"] as? String
      == "RefineIDSafariExtension.SafariWebExtensionHandler",
    configuration["NSExtensionMainStoryboard"] == nil
  else {
    return false
  }
  if let attributes = configuration["NSExtensionAttributes"] {
    return attributes is [String: Any]
  }
  return true
}

/// Apple's Info.plist Key Reference, UIDeviceFamily table.
private enum ReleaseDeviceFamily: Int, CaseIterable {
  case phone = 1
  case tablet = 2
}

/// Every shipping configuration in Version.xcconfig is universal.
///
/// The phone checks NFC at run time and the tablet can use USB or RAPP.
private func releaseSupportsUniversalApp(_ plist: [String: Any]) -> Bool {
  guard let families = plist["UIDeviceFamily"] as? [NSNumber],
    families.count == ReleaseDeviceFamily.allCases.count,
    let requirements = plist["UIRequiredDeviceCapabilities"] as? [String],
    requirements.contains("arm64"), !requirements.contains("nfc")
  else { return false }
  var remaining = Set(ReleaseDeviceFamily.allCases)
  for raw in families {
    guard CFGetTypeID(raw) == CFNumberGetTypeID(), !CFNumberIsFloatType(raw),
      let code = Int(exactly: raw), let family = ReleaseDeviceFamily(rawValue: code),
      remaining.remove(family) != nil
    else { return false }
  }
  return remaining.isEmpty
}

/// A single app in Products/Applications is the entire shipping product.
///
/// Count nested apps too, including apps with no additional Mach-O file.
private func releaseHasOnlyApp(_ expected: URL, in products: URL) -> Bool {
  let apps = releaseDescendants(of: products).filter { $0.pathExtension.lowercased() == "app" }
  guard apps.count == 1, let app = apps.first,
    app.standardizedFileURL.path == expected.standardizedFileURL.path,
    let info = try? app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
  else { return false }
  return info.isDirectory == true && info.isSymbolicLink == false
}

private func inspectReleaseArchive(
  _ archive: URL,
  expectedMarketingVersion: String? = nil,
  expectedBuildNumber: String? = nil
) {
  let layout = releaseArchiveLayout(at: archive)
  releaseNote("archive is \(layout.platform)")

  guard releaseIsDirectory(layout.tokenBundle) else {
    releaseFail("embedded extension missing: \(layout.tokenBundle.path)")
  }
  if layout.hasRapp {
    guard releaseIsDirectory(layout.rappBundle) else {
      releaseFail("embedded extension missing: \(layout.rappBundle.path)")
    }
  } else if releaseIsDirectory(layout.rappBundle) {
    releaseFail(
      "RAPP persistent-token extension is gated out of shipping "
        + "candidates: \(layout.rappBundle.path)"
    )
  }
  if layout.hasDiscovery {
    guard releaseIsDirectory(layout.discoveryBundle) else {
      releaseFail("embedded extension missing: \(layout.discoveryBundle.path)")
    }
  } else if releaseIsDirectory(layout.discoveryBundle) {
    releaseFail("discovery extension is iOS-only: \(layout.discoveryBundle.path)")
  }
  if layout.hasSafari {
    guard releaseIsDirectory(layout.safariBundle) else {
      releaseFail("embedded extension missing: \(layout.safariBundle.path)")
    }
  } else if releaseIsDirectory(layout.safariBundle) {
    releaseFail("Safari Web eID extension is macOS-only: \(layout.safariBundle.path)")
  }

  var executables = [layout.appExecutable, layout.tokenExecutable]
  var bundles = [layout.app, layout.tokenBundle]
  var extensions = [layout.tokenBundle]
  var extensionPlists = [layout.tokenPlist]
  if layout.hasRapp {
    executables.append(layout.rappExecutable)
    bundles.append(layout.rappBundle)
    extensions.append(layout.rappBundle)
    extensionPlists.append(layout.rappPlist)
  }
  if layout.hasDiscovery {
    executables.append(layout.discoveryExecutable)
    bundles.append(layout.discoveryBundle)
    extensions.append(layout.discoveryBundle)
    extensionPlists.append(layout.discoveryPlist)
  }
  if layout.hasSafari {
    executables.append(layout.safariExecutable)
    bundles.append(layout.safariBundle)
    extensions.append(layout.safariBundle)
    extensionPlists.append(layout.safariPlist)
  }

  let products = archive.appendingPathComponent("Products")
  guard releaseHasOnlyApp(layout.app, in: products) else {
    releaseFail("archive must contain only Products/Applications/RefineID.app")
  }

  let pluginCount: Int
  do {
    pluginCount = try releaseFileManager.contentsOfDirectory(
      at: layout.plugins,
      includingPropertiesForKeys: nil
    ).count
  } catch {
    releaseFail("could not inspect \(layout.plugins.path): \(error.localizedDescription)")
  }
  let expectedPluginCount = extensions.count
  guard pluginCount == expectedPluginCount else {
    releaseFail("expected \(expectedPluginCount) plug-in(s), found \(pluginCount)")
  }
  releaseNote("one app, \(expectedPluginCount) embedded extension(s)")

  let expectedExecutablePaths = Set(executables.map(\.standardizedFileURL.path))
  var unexpectedMachO: [String] = []
  let descendants = releaseDescendants(of: layout.app)
  for url in descendants {
    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
      let regular = values.isRegularFile
    else { releaseFail("could not inspect the type of an archive entry") }
    guard regular,
      !expectedExecutablePaths.contains(url.standardizedFileURL.path)
    else {
      continue
    }
    let result = releaseRun(
      "/usr/bin/file",
      ["-b", url.path],
      capture: true,
      allowFailure: true
    )
    guard result.status == 0 else { releaseFail("could not identify an archive entry") }
    if result.stdout.contains("Mach-O") {
      unexpectedMachO.append(url.lastPathComponent)
    }
  }
  guard unexpectedMachO.isEmpty else {
    releaseFail("unexpected Mach-O files:\n\(unexpectedMachO.joined(separator: "\n"))")
  }
  for forbidden in ["dylib", "framework", "so", "a"] {
    if let hit = descendants.first(where: { $0.pathExtension.lowercased() == forbidden }) {
      releaseFail("forbidden *.\(forbidden) content in \(hit.lastPathComponent)")
    }
  }
  releaseNote("no unexpected executables, libraries, or frameworks")

  for executable in executables {
    let output = releaseRun(
      "/usr/bin/lipo",
      ["-archs", executable.path],
      capture: true
    ).stdout
    let architectures = Set(output.split(whereSeparator: \.isWhitespace).map(String.init))
    guard architectures == layout.expectedArchitectures else {
      releaseFail(
        "\(executable.path) architectures: "
          + "'\(architectures.sorted().joined(separator: " "))' "
          + "(expected \(layout.expectedArchitectures.sorted().joined(separator: " ")))"
      )
    }
  }
  releaseNote(
    "all binaries are \(layout.expectedArchitectures.sorted().joined(separator: " "))"
  )

  let forbiddenStrings =
    #"refineid-token-extension\.log|Uniffi callback interface .*handle missing in uniffiFree|"#
    + #"\[(persistent-relay|persistent-token)\]|"#
    + #"^(sign|session|discovery|mintFromPrime|createToken|supports|beginAuth|unseal|reader|prime): |"#
    + #"^--(diagnostics|trace|reset-card-state|forget-can|prime)$"#
  guard let forbiddenPattern = try? NSRegularExpression(pattern: forbiddenStrings) else {
    releaseFail("invalid internal diagnostic string pattern")
  }
  for executable in executables {
    let output = releaseBinaryStrings(executable)
    if output.split(whereSeparator: \.isNewline).contains(where: { line in
      let text = String(line)
      let range = NSRange(text.startIndex..<text.endIndex, in: text)
      return forbiddenPattern.firstMatch(in: text, range: range) != nil
    }) {
      // A matched binary string is untrusted and may itself contain sensitive text.
      releaseFail("\(executable.lastPathComponent): diagnostic or logging strings present")
    }
  }
  releaseNote("no diagnostic or logging strings in any binary")

  for executable in executables {
    let output = releaseRun(
      "/usr/bin/otool",
      ["-l", executable.path],
      capture: true
    ).stdout
    let coverageCount = output.split(whereSeparator: \.isNewline).filter {
      $0.contains("__llvm_prf") || $0.contains("__llvm_cov")
    }.count
    guard coverageCount == 0 else {
      releaseFail(
        "\(executable.lastPathComponent): \(coverageCount) coverage sections present"
      )
    }
  }
  releaseNote("no coverage instrumentation")

  let entitlementRules: [(bundle: URL, allowed: Set<String>, required: Set<String>)]
  if layout.platform == "macOS" {
    let signingEntitlements: Set<String> = [
      "com.apple.application-identifier",
      "com.apple.developer.team-identifier",
      "com.apple.security.get-task-allow",
    ]
    // The Mac requests a remote card. Only the app can listen for SCS.
    var appEntitlements: Set<String> = [
      "com.apple.security.app-sandbox",
      "com.apple.security.application-groups",
      "com.apple.security.files.user-selected.read-write",
      "com.apple.security.network.client",
      "com.apple.security.network.server",
      "com.apple.security.smartcard",
      "keychain-access-groups",
    ]
    if layout.hasRapp {
      appEntitlements.insert("com.apple.security.device.bluetooth")
    }
    var rules: [(bundle: URL, allowed: Set<String>, required: Set<String>)] = [
      (
        layout.app,
        signingEntitlements.union(appEntitlements),
        appEntitlements
      ),
      (
        layout.tokenBundle,
        signingEntitlements.union([
          "com.apple.security.app-sandbox",
          "com.apple.security.application-groups",
          "com.apple.security.smartcard",
          "keychain-access-groups",
        ]),
        [
          "com.apple.security.app-sandbox",
          "com.apple.security.application-groups",
          "com.apple.security.smartcard",
        ]
      ),
    ]
    if layout.hasRapp {
      rules.append(
        (
          layout.rappBundle,
          signingEntitlements.union([
            "com.apple.security.app-sandbox",
            "com.apple.security.application-groups",
            "com.apple.security.network.client",
            "keychain-access-groups",
          ]),
          [
            "com.apple.security.app-sandbox",
            "com.apple.security.application-groups",
            "com.apple.security.network.client",
            "keychain-access-groups",
          ]
        )
      )
    }
    if layout.hasSafari {
      rules.append(
        (
          layout.safariBundle,
          signingEntitlements.union([
            "com.apple.security.app-sandbox",
            "com.apple.security.application-groups",
          ]),
          [
            "com.apple.security.app-sandbox",
            "com.apple.security.application-groups",
          ]
        )
      )
    }
    entitlementRules = rules
  } else {
    let signingEntitlements: Set<String> = [
      "application-identifier",
      "com.apple.developer.team-identifier",
      "get-task-allow",
    ]
    let tokenAllowed = signingEntitlements.union([
      "keychain-access-groups",
      "com.apple.developer.nfc.readersession.formats",
    ])
    let cardTokenAllowed = signingEntitlements.union([
      "keychain-access-groups",
      "com.apple.security.application-groups",
    ])
    // The app alone raises the time-sensitive summons that brings the
    // holder to the phone when a paired computer needs the card, and shares
    // its App Group container with the Safari Web eID and card token extensions.
    let appAllowed = tokenAllowed.union([
      "com.apple.security.application-groups",
      "com.apple.developer.usernotifications.time-sensitive",
    ])
    let safariAllowed = signingEntitlements.union([
      "com.apple.security.application-groups",
      "keychain-access-groups",
    ])
    entitlementRules = bundles.map { bundle in
      if bundle == layout.app {
        return (
          bundle,
          appAllowed,
          ["keychain-access-groups", "com.apple.security.application-groups"]
        )
      }
      if bundle == layout.tokenBundle || (layout.hasRapp && bundle == layout.rappBundle) {
        return (
          bundle,
          cardTokenAllowed,
          ["keychain-access-groups", "com.apple.security.application-groups"]
        )
      }
      if layout.hasSafari && bundle == layout.safariBundle {
        return (
          bundle,
          safariAllowed,
          ["com.apple.security.application-groups", "keychain-access-groups"]
        )
      }
      return (bundle, tokenAllowed, ["keychain-access-groups"])
    }
  }
  for rule in entitlementRules {
    let entitlements = releaseEntitlements(of: rule.bundle)
    let keys = Set(entitlements.keys)
    let missing = rule.required.subtracting(keys)
    guard missing.isEmpty else {
      releaseFail(
        "\(rule.bundle.path): missing \(missing.sorted().joined(separator: ", ")) entitlement"
      )
    }
    let stray = keys.subtracting(rule.allowed)
    guard stray.isEmpty else {
      releaseFail(
        "\(rule.bundle.path): unreviewed entitlements:\n"
          + stray.sorted().joined(separator: "\n")
      )
    }
    if rule.required.contains("com.apple.security.application-groups") {
      guard
        let groups = entitlements["com.apple.security.application-groups"] as? [String],
        groups == ["group.fi.refineid.RefineID"]
      else {
        releaseFail(
          "\(rule.bundle.path): application-groups entitlement must contain only "
            + "group.fi.refineid.RefineID"
        )
      }
    }
    if layout.platform != "macOS", layout.hasSafari, rule.bundle == layout.safariBundle {
      guard
        let keychainGroups = entitlements["keychain-access-groups"] as? [String],
        keychainGroups == ["com.apple.token"]
      else {
        releaseFail(
          "\(rule.bundle.path): iOS Safari extension keychain-access-groups must contain only "
            + "com.apple.token"
        )
      }
    }
  }
  if layout.platform == "macOS" {
    let appEntitlements = releaseEntitlements(of: layout.app)
    let readerEntitlements = releaseEntitlements(of: layout.tokenBundle)
    for entitlement in [
      "com.apple.security.network.client",
      "com.apple.security.network.server",
    ] {
      guard readerEntitlements[entitlement] == nil else {
        releaseFail(
          "\(layout.tokenBundle.path): direct-reader driver carries \(entitlement)"
        )
      }
    }
    if layout.hasRapp {
      let rappEntitlements = releaseEntitlements(of: layout.rappBundle)
      guard appEntitlements["com.apple.security.network.client"] as? Bool == true else {
        releaseFail(
          "\(layout.app.path): missing RAPP entitlement com.apple.security.network.client")
      }
      guard rappEntitlements["com.apple.security.network.client"] as? Bool == true else {
        releaseFail(
          "\(layout.rappBundle.path): missing RAPP entitlement com.apple.security.network.client"
        )
      }
      guard appEntitlements["com.apple.security.device.bluetooth"] as? Bool == true,
        appEntitlements["com.apple.security.network.server"] as? Bool == true
      else {
        releaseFail("Mac app requires Bluetooth for RAPP and network.server for SCS")
      }
      guard rappEntitlements["com.apple.security.network.server"] == nil else {
        releaseFail("RAPP requester must not listen")
      }
      guard let groups = appEntitlements["keychain-access-groups"] as? [String],
        groups.count == 1, groups.first?.hasSuffix(".fi.refineid.ReFineID") == true,
        rappEntitlements["keychain-access-groups"] as? [String] == groups
      else {
        releaseFail("RAPP requester must share the Mac app's pairing keychain group")
      }
      guard rappEntitlements["com.apple.security.smartcard"] == nil else {
        releaseFail("\(layout.rappBundle.path): RAPP requester carries direct-card access")
      }
      releaseNote("RAPP and direct-reader entitlements are separated")
      releaseNote("Only the Mac app carries the SCS listener entitlement")
    } else {
      // A candidate without the remote card keeps outbound network
      // access for timestamps and revocation checks, and nothing
      // listens: a server entitlement in a build with no listener is
      // a question App Review is owed an answer to.
      guard appEntitlements["com.apple.security.network.client"] as? Bool == true else {
        releaseFail(
          "\(layout.app.path): missing com.apple.security.network.client; "
            + "timestamps and revocation checks need it"
        )
      }
      guard appEntitlements["com.apple.security.network.server"] == nil else {
        releaseFail("network.server entitlement present without the remote card")
      }
      guard appEntitlements["com.apple.security.device.bluetooth"] == nil else {
        releaseFail("bluetooth entitlement present without the remote card")
      }
      releaseNote("no server entitlement; the remote card is gated off")
    }
  }
  releaseNote("entitlements match the reviewed allowlist")

  if layout.platform == "iOS" {
    let entitlements = releaseEntitlements(of: layout.app)
    guard let groups = entitlements["keychain-access-groups"] as? [String],
      let firstGroup = groups.first,
      firstGroup.hasSuffix(".fi.refineid.ReFineID")
    else {
      releaseFail("the app's own keychain access group is not first")
    }
    releaseNote("app's own keychain group is first (\(firstGroup))")
  }

  let appTeam = releaseTeamIdentifier(of: layout.app)
  for extensionBundle in extensions {
    let extensionTeam = releaseTeamIdentifier(of: extensionBundle)
    guard extensionTeam == appTeam else {
      releaseFail(
        "team mismatch: app '\(appTeam)' vs "
          + "\(extensionBundle.path) '\(extensionTeam)'"
      )
    }
  }
  releaseNote("app and embedded extensions signed by the same team (\(appTeam))")

  let appPlist = releasePlist(at: layout.appPlist)
  guard let appVersion = appPlist["CFBundleShortVersionString"] as? String,
    let appBuild = appPlist["CFBundleVersion"] as? String
  else {
    releaseFail("app version or build is missing from \(layout.appPlist.path)")
  }
  guard ReleaseBundleNumber(appVersion, as: .marketing) != nil else {
    releaseFail("invalid CFBundleShortVersionString '\(appVersion)' in \(layout.appPlist.path)")
  }
  guard let archiveBuild = ReleaseBundleNumber(appBuild, as: .build) else {
    releaseFail("invalid CFBundleVersion '\(appBuild)' in \(layout.appPlist.path)")
  }
  if let expectedMarketingVersion, appVersion != expectedMarketingVersion {
    releaseFail(
      "archive version mismatch: expected \(expectedMarketingVersion), found \(appVersion)")
  }
  if let expectedBuildNumber, !archiveBuild.matchesStamp(expectedBuildNumber) {
    releaseFail(
      "archive build mismatch: expected \(expectedBuildNumber), found \(appBuild)")
  }
  for plistURL in extensionPlists {
    let plist = releasePlist(at: plistURL)
    guard plist["CFBundleShortVersionString"] as? String == appVersion else {
      releaseFail("version mismatch: app \(appVersion) vs \(plistURL.path)")
    }
    guard archiveBuild.matchesStamp(plist["CFBundleVersion"] as? String) else {
      releaseFail("build mismatch: app \(appBuild) vs \(plistURL.path)")
    }
  }
  releaseNote("app and embedded extensions are version \(appVersion) (\(appBuild))")

  if layout.hasRapp {
    guard let bluetoothUsage = appPlist["NSBluetoothAlwaysUsageDescription"] as? String,
      !bluetoothUsage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      releaseFail("NSBluetoothAlwaysUsageDescription missing from the containing app")
    }
    guard let localNetworkUsage = appPlist["NSLocalNetworkUsageDescription"] as? String,
      !localNetworkUsage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      releaseFail("NSLocalNetworkUsageDescription missing from the containing app")
    }
    guard let bonjourServices = appPlist["NSBonjourServices"] as? [String],
      bonjourServices.contains("_refineid-stream._tcp")
    else {
      releaseFail("NSBonjourServices does not declare _refineid-stream._tcp")
    }
    releaseNote("RAPP local-network privacy and Bonjour declarations are present")
  } else {
    // A candidate without the remote card must ask for nothing the
    // gated feature would have used: a local-network prompt string or
    // a Bonjour declaration in a build that never browses is a
    // question App Review is owed an answer to.
    guard appPlist["NSLocalNetworkUsageDescription"] == nil else {
      releaseFail("NSLocalNetworkUsageDescription present without the remote card")
    }
    guard appPlist["NSBluetoothAlwaysUsageDescription"] == nil else {
      releaseFail("NSBluetoothAlwaysUsageDescription present without the remote card")
    }
    guard appPlist["NSBonjourServices"] == nil else {
      releaseFail("NSBonjourServices present without the remote card")
    }
    // Only RAPP uses Bluetooth, so a build without it must not link
    // CoreBluetooth anywhere: a reference rejects the upload
    // (ITMS-90683) even with the declarations gone.
    let bluetoothBinaries = executables.filter(releaseLinksBluetooth)
    guard bluetoothBinaries.isEmpty else {
      releaseFail(
        "CoreBluetooth linked without the remote card: "
          + bluetoothBinaries.map(\.lastPathComponent).joined(separator: ", "))
    }
    releaseNote("no local-network or Bonjour declarations; the remote card is gated off")
  }

  if layout.platform == "macOS" {
    // Document verification is enabled on macOS: the app declares Viewer/Alternate
    // document types for PDF, ASiC-E and BDOC, and imports both container UTIs.
    let documentTypes = appPlist["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
    let viewerAlternateTypes = Set(
      documentTypes.flatMap { entry -> [String] in
        guard entry["CFBundleTypeRole"] as? String == "Viewer",
          entry["LSHandlerRank"] as? String == "Alternate"
        else { return [] }
        return entry["LSItemContentTypes"] as? [String] ?? []
      })
    let requiredDocumentTypes = Set(["com.adobe.pdf", "org.etsi.asic-e", "ee.ria.bdoc"])
    guard requiredDocumentTypes.isSubset(of: viewerAlternateTypes) else {
      releaseFail(
        "CFBundleDocumentTypes missing required Viewer/Alternate verification types on macOS")
    }
    let importedTypes =
      (appPlist["UTImportedTypeDeclarations"] as? [[String: Any]] ?? [])
      .compactMap { $0["UTTypeIdentifier"] as? String }
    guard importedTypes.contains("org.etsi.asic-e") else {
      releaseFail("org.etsi.asic-e UTI missing on macOS; ASiC-E signing and verification need it")
    }
    guard importedTypes.contains("ee.ria.bdoc") else {
      releaseFail("ee.ria.bdoc UTI missing on macOS; BDOC verification needs it")
    }
    let settingsBundle = layout.appResources.appendingPathComponent("Settings.bundle")
    guard !releaseFileManager.fileExists(atPath: settingsBundle.path) else {
      releaseFail("Settings.bundle present on macOS: \(settingsBundle.path)")
    }
    releaseNote(
      "document-viewer and ASiC-E/BDOC declarations verified; no Settings.bundle on macOS")
  }

  let readerConfiguration = releaseTokenExtensionConfiguration(at: layout.tokenPlist)
  guard readerConfiguration.point == "com.apple.ctk-tokens",
    readerConfiguration.attributes["com.apple.ctk.class-id"] as? String
      == "fi.refineid.ReFineID.token",
    readerConfiguration.attributes["com.apple.ctk.driver-class"] as? String
      == "RefineIDTokenExtension.TokenDriver",
    readerConfiguration.attributes["com.apple.ctk.token-type"] as? String
      == "smartcard"
  else {
    releaseFail("direct-reader CryptoTokenKit extension configuration is incorrect")
  }
  if layout.hasRapp {
    let rappConfiguration = releaseTokenExtensionConfiguration(at: layout.rappPlist)
    guard rappConfiguration.point == "com.apple.ctk-tokens",
      rappConfiguration.attributes["com.apple.ctk.class-id"] as? String
        == "fi.refineid.ReFineID.rapp-token",
      rappConfiguration.attributes["com.apple.ctk.driver-class"] as? String
        == "RefineIDRappTokenExtension.PersistentTokenDriver",
      rappConfiguration.attributes["com.apple.ctk.token-type"] == nil
    else {
      releaseFail("RAPP persistent-token extension configuration is incorrect")
    }
    releaseNote("reader and RAPP CryptoTokenKit drivers are distinct")
  }
  if layout.hasSafari {
    let safariPlist = releasePlist(at: layout.safariPlist)
    guard releaseSafariExtensionConfigurationIsValid(in: safariPlist) else {
      releaseFail("Safari Web eID extension point or handler configuration is incorrect")
    }
    releaseNote("Safari Web eID extension configuration verified")
  }

  if layout.platform == "iOS" {
    guard appPlist["MinimumOSVersion"] as? String == "26.0" else {
      releaseFail(
        "the iOS artifact does not require iOS 26.0; shipping "
          + "configurations demand it (Version.xcconfig)"
      )
    }
    guard releaseSupportsUniversalApp(appPlist) else {
      releaseFail(
        "expected an arm64 iPhone and iPad app with no NFC requirement (Version.xcconfig)")
    }
    releaseNote("universal iPhone and iPad artifact requiring iOS 26.0 and arm64")
    guard
      let usesNonExemptEncryption =
        appPlist["ITSAppUsesNonExemptEncryption"] as? Bool
    else {
      releaseFail("ITSAppUsesNonExemptEncryption missing from the app Info.plist")
    }
    if usesNonExemptEncryption {
      let code = appPlist["ITSEncryptionExportComplianceCode"] as? String
      guard let code, !code.isEmpty else {
        releaseFail(
          "ITSAppUsesNonExemptEncryption is true but "
            + "ITSEncryptionExportComplianceCode is missing. "
            + "App Store Connect rejects that upload with 90592."
        )
      }
      releaseNote("export compliance answered (non-exempt, code present)")
    } else {
      releaseNote("export compliance answered (exempt from documentation)")
    }
    let settingsBundle = layout.appResources.appendingPathComponent("Settings.bundle")
    guard releaseIsDirectory(settingsBundle) else {
      releaseFail("Settings.bundle missing from the iOS app: \(settingsBundle.path)")
    }
  }

  if layout.hasDiscovery {
    guard let discoveryAIDs = releaseDiscoveryAIDs(layout.discoveryPlist) else {
      releaseFail(
        "discovery extension declares no valid com.apple.ctk.aid; no card is ever polled"
      )
    }
    if layout.platform == "iOS" {
      let key = "com.apple.developer.nfc.readersession.iso7816.select-identifiers"
      guard let values = appPlist[key] as? [String],
        let selected = ReleaseApplicationIdentifier.list(values),
        discoveryAIDs.isSubset(of: selected)
      else {
        releaseFail("iOS NFC select-identifiers must be valid and include every discovery AID")
      }
    }
  }
  guard !releaseHasAIDKey(layout.tokenPlist) else {
    releaseFail("token extension declares com.apple.ctk.aid; the token will never be minted")
  }
  if layout.hasRapp, releaseHasAIDKey(layout.rappPlist) {
    releaseFail("RAPP persistent-token extension must not declare a card AID")
  }
  if layout.hasDiscovery {
    releaseNote("AID declared by the discovery extension only")
  } else {
    releaseNote("no AID declared; a Mac reader hands the card over without one")
  }

  let privacyManifest = layout.appResources.appendingPathComponent("PrivacyInfo.xcprivacy")
  guard releaseFileManager.fileExists(atPath: privacyManifest.path) else {
    releaseFail("missing PrivacyInfo.xcprivacy in app resources")
  }
  releaseNote("privacy manifest present")

  // List attribute names only. A failed traversal cannot establish a clean archive.
  let attributes = releaseRun(
    "/usr/bin/xattr", ["-rs", layout.app.path], capture: true, allowFailure: true)
  guard attributes.status == 0 else { releaseFail("could not inspect archive attributes") }
  guard
    !attributes.stdout.split(whereSeparator: \.isNewline).contains(where: {
      $0.hasSuffix(": com.apple.quarantine")
    })
  else { releaseFail("quarantined files in archive") }
  releaseNote("no quarantine attributes")

  let verification = releaseRun(
    "/usr/bin/codesign",
    ["--verify", "--deep", "--strict", layout.app.path],
    capture: true,
    allowFailure: true
  )
  guard verification.status == 0 else {
    releaseFail(
      verification.combinedOutput.isEmpty
        ? "codesign verification failed"
        : "codesign verification failed:\n\(verification.combinedOutput)"
    )
  }
  releaseNote("codesign verifies (deep, strict)")
  print("PASS: \(archive.path) (\(layout.platform))")
}

private enum ReleaseCandidatePlatform: String, CaseIterable {
  case ios
  case macos

  var destination: String {
    switch self {
    case .ios: "generic/platform=iOS"
    case .macos: "generic/platform=macOS"
    }
  }
}

private struct ReleaseUploadCredentials: Equatable {
  let keyID: String
  let issuerID: String
  let privateKeyPath: String
}

private let ascAPIBase = "https://api.appstoreconnect.apple.com"
private let ascTokenLifetimeSeconds = 1_200
private let ascTokenRefreshMarginSeconds = 60
private let httpSuccessStatusRange = 200..<300
private let httpTooManyRequestsStatus = 429
private let httpServerErrorStatusRange = 500..<600

private func releaseHomeDirectory(
  environment: [String: String] = ProcessInfo.processInfo.environment
) -> URL {
  if let override = environment["HOME"], !override.isEmpty {
    return URL(fileURLWithPath: override, isDirectory: true)
  }
  return releaseFileManager.homeDirectoryForCurrentUser
}

private func releaseExpandHome(_ value: String, home: String) -> String {
  let expanded = value.replacingOccurrences(of: "$HOME", with: home)
  if expanded == "~" {
    return home
  }
  if expanded.hasPrefix("~/") {
    return home + expanded.dropFirst()
  }
  return expanded
}

// Loads ProcessInfo.processInfo.environment and fills in unset variables from
// ~/.appstoreconnect/env. Explicit caller environment variables take precedence.
private func releaseEnvironment() -> [String: String] {
  let callerEnvironment = ProcessInfo.processInfo.environment
  var environment = callerEnvironment
  let homeDirectory = releaseHomeDirectory(environment: callerEnvironment)
  let home = homeDirectory.path
  let envURL = homeDirectory.appendingPathComponent(".appstoreconnect/env")
  guard let contents = try? String(contentsOf: envURL, encoding: .utf8) else {
    return environment
  }

  for originalLine in contents.split(whereSeparator: \.isNewline) {
    var line = originalLine.trimmingCharacters(in: .whitespaces)
    if line.hasPrefix("export ") {
      line.removeFirst("export ".count)
      line = line.trimmingCharacters(in: .whitespaces)
    }
    guard !line.isEmpty, !line.hasPrefix("#"), let separator = line.firstIndex(of: "=") else {
      continue
    }
    let key = line[..<separator].trimmingCharacters(in: .whitespaces)
    guard !key.isEmpty, callerEnvironment[key] == nil else {
      continue
    }
    var value = line[line.index(after: separator)...]
      .trimmingCharacters(in: .whitespaces)
    if let open = value.first, open == "\"" || open == "'",
      value.dropFirst().last == open
    {
      value.removeFirst()
      value.removeLast()
    }
    environment[key] = releaseExpandHome(value, home: home)
  }
  return environment
}

private func releasePrivateKeyPath(
  environment: [String: String],
  keyID: String
) -> String {
  let homeDirectory = releaseHomeDirectory(environment: environment)
  if let configured = environment["ASC_PRIVATE_KEY_PATH"], !configured.isEmpty {
    return releaseExpandHome(configured, home: homeDirectory.path)
  }
  return
    homeDirectory
    .appendingPathComponent(".appstoreconnect/private_keys/AuthKey_\(keyID).p8")
    .path
}

/// The credentials when the environment carries a complete set, nil
/// otherwise.
///
/// Profile assurance wants them even on a local export;
/// only an upload or store call hard-requires them.
private func releaseUploadCredentialsIfAvailable() -> ReleaseUploadCredentials? {
  let environment = releaseEnvironment()
  guard let keyID = environment["ASC_KEY_ID"], !keyID.isEmpty,
    let issuerID = environment["ASC_ISSUER_ID"], !issuerID.isEmpty
  else {
    return nil
  }
  let privateKeyPath = releasePrivateKeyPath(environment: environment, keyID: keyID)
  guard releaseFileManager.fileExists(atPath: privateKeyPath) else {
    return nil
  }
  return ReleaseUploadCredentials(
    keyID: keyID,
    issuerID: issuerID,
    privateKeyPath: privateKeyPath
  )
}

private func releaseUploadCredentials() -> ReleaseUploadCredentials {
  if let credentials = releaseUploadCredentialsIfAvailable() {
    return credentials
  }
  let environment = releaseEnvironment()
  guard let keyID = environment["ASC_KEY_ID"], !keyID.isEmpty else {
    releaseFail("ASC_KEY_ID is not set")
  }
  guard let issuerID = environment["ASC_ISSUER_ID"], !issuerID.isEmpty else {
    releaseFail("ASC_ISSUER_ID is not set")
  }
  let privateKeyPath = releasePrivateKeyPath(environment: environment, keyID: keyID)
  releaseFail("no key at \(privateKeyPath); download the .p8 from App Store Connect")
}

// MARK: - App Store Connect API client

nonisolated(unsafe) private var cachedAPIToken:
  (credentials: ReleaseUploadCredentials, token: String, expiresAt: Int)?

/// A 20-minute ES256 token for the team API key, minted with CryptoKit and
/// reused across calls in this invocation until its refresh margin.
///
/// The .p8 is
/// a PKCS#8 P-256 private key; CryptoKit's raw signature is r||s, which is the
/// ES256 JWS form.
private func releaseAPIToken(_ credentials: ReleaseUploadCredentials) -> String {
  let now = Int(Date().timeIntervalSince1970)
  if let cached = cachedAPIToken,
    cached.credentials == credentials,
    now + ascTokenRefreshMarginSeconds < cached.expiresAt
  {
    return cached.token
  }
  guard let pem = try? String(contentsOfFile: credentials.privateKeyPath, encoding: .utf8) else {
    releaseFail("no key at \(credentials.privateKeyPath); download the .p8 from App Store Connect")
  }
  guard let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) else {
    releaseFail("the .p8 at \(credentials.privateKeyPath) is not a readable P-256 key")
  }
  func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
  let expiresAt = now + ascTokenLifetimeSeconds
  let header = ["alg": "ES256", "kid": credentials.keyID, "typ": "JWT"]
  let payload: [String: Any] = [
    "iss": credentials.issuerID,
    "iat": now,
    "exp": expiresAt,
    "aud": "appstoreconnect-v1",
  ]
  guard
    let headerData = try? JSONSerialization.data(withJSONObject: header),
    let payloadData = try? JSONSerialization.data(withJSONObject: payload)
  else {
    releaseFail("could not serialize App Store Connect JWT claims")
  }
  let signingInput = "\(base64URL(headerData)).\(base64URL(payloadData))"
  guard let signature = try? key.signature(for: Data(signingInput.utf8)) else {
    releaseFail("could not sign App Store Connect JWT with \(credentials.privateKeyPath)")
  }
  let minted = "\(signingInput).\(base64URL(signature.rawRepresentation))"
  cachedAPIToken = (credentials, minted, expiresAt)
  return minted
}

private func ascAPIToken(_ credentials: ReleaseUploadCredentials? = nil) -> String {
  if let credentials {
    return releaseAPIToken(credentials)
  }
  let now = Int(Date().timeIntervalSince1970)
  if let cached = cachedAPIToken, now + ascTokenRefreshMarginSeconds < cached.expiresAt {
    return cached.token
  }
  return releaseAPIToken(releaseUploadCredentials())
}

private struct ReleaseAPIResponse {
  let status: Int
  let data: Data
  let body: [String: Any]
  let text: String
}

/// One synchronous App Store Connect API call: its HTTP status, raw bytes,
/// parsed JSON body (empty when the response body is empty), and UTF-8 text.
///
/// Brackets in query parameters (filter[bundleId]) are percent-encoded.
private func apiResponse(
  _ method: String,
  _ path: String,
  body: [String: Any]? = nil,
  credentials: ReleaseUploadCredentials? = nil
) -> ReleaseAPIResponse {
  let encoded =
    path
    .replacingOccurrences(of: "[", with: "%5B")
    .replacingOccurrences(of: "]", with: "%5D")
  let target =
    encoded.hasPrefix("\(ascAPIBase)/")
    ? encoded
    : (encoded.hasPrefix("/") ? ascAPIBase + encoded : "")
  guard !target.isEmpty,
    let url = URL(string: target),
    url.scheme == "https",
    url.host == "api.appstoreconnect.apple.com"
  else {
    releaseFail("bad path: \(path)")
  }
  var request = URLRequest(url: url)
  request.httpMethod = method
  request.setValue("Bearer \(ascAPIToken(credentials))", forHTTPHeaderField: "Authorization")
  if let body {
    guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
      releaseFail("could not serialize request body for \(method) \(path)")
    }
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = bodyData
  }
  let semaphore = DispatchSemaphore(value: 0)
  var data = Data()
  var status = 0
  var transportError: Error?
  URLSession.shared.dataTask(with: request) { responseData, response, error in
    data = responseData ?? Data()
    status = (response as? HTTPURLResponse)?.statusCode ?? 0
    transportError = error
    semaphore.signal()
  }.resume()
  semaphore.wait()
  let parsed =
    data.isEmpty
    ? [:]
    : (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
  let decodedText = String(data: data, encoding: .utf8) ?? ""
  let text =
    decodedText.isEmpty && status == 0
    ? (transportError?.localizedDescription ?? "")
    : decodedText
  return ReleaseAPIResponse(status: status, data: data, body: parsed, text: text)
}

/// One synchronous App Store Connect API call. Returns the parsed body, or
///
/// fails the run with the API's own error on any non-2xx response.
@discardableResult
private func api(
  _ method: String,
  _ path: String,
  body: [String: Any]? = nil,
  credentials: ReleaseUploadCredentials? = nil
) -> [String: Any] {
  let response = apiResponse(method, path, body: body, credentials: credentials)
  guard httpSuccessStatusRange.contains(response.status) else {
    releaseFail("HTTP \(response.status) on \(method) \(path): \(response.text)")
  }
  return response.body
}

/// Only an absent or null continuation marks the end of a collection.
private func releaseContinuation(_ page: [String: Any]) -> String? {
  guard let raw = page["links"] else { return nil }
  guard let links = raw as? [String: Any] else { releaseFail("malformed collection links") }
  guard let next = links["next"], !(next is NSNull) else { return nil }
  guard let path = next as? String, path.hasPrefix("/") || path.hasPrefix(ascAPIBase + "/"),
    !path.hasPrefix("//"), !path.contains(where: \.isWhitespace)
  else { releaseFail("malformed collection continuation") }
  return path
}

/// Visit collections as each response arrives, so reports can retain completed rows.
private func releasePages(
  _ initialPath: String,
  maxPages: Int = 100,
  fetch: (String) -> [String: Any],
  receive: ([[String: Any]], [[String: Any]]) -> Void
) {
  var nextPath: String? = initialPath
  var seen = Set<String>()
  while let currentPath = nextPath {
    guard seen.count < maxPages, seen.insert(currentPath).inserted else {
      releaseFail("App Store Connect pagination repeated or exceeded its limit")
    }
    let page = fetch(currentPath)
    guard let pageData = page["data"] as? [[String: Any]] else {
      releaseFail("unexpected App Store Connect collection shape")
    }
    nextPath = releaseContinuation(page)
    receive(pageData, page["included"] as? [[String: Any]] ?? [])
  }
}

/// Follow links.next even when a build or profile is absent from the first page.
private func apiAllPages(
  _ initialPath: String,
  credentials: ReleaseUploadCredentials? = nil
) -> (data: [[String: Any]], included: [[String: Any]]) {
  var allData: [[String: Any]] = []
  var allIncluded: [[String: Any]] = []
  let fetch = { (path: String) in api("GET", path, credentials: credentials) }
  releasePages(initialPath, fetch: fetch) { data, included in
    allData.append(contentsOf: data)
    allIncluded.append(contentsOf: included)
  }
  return (allData, allIncluded)
}

/// Apple's CFBundleVersion has one to three decimal components.
///
/// Missing build components compare as zero. CFBundleShortVersionString
/// requires a complete major.minor.patch. RefineID release policy also
/// rejects leading zeroes and limits either field to 18 ASCII characters.
private struct ReleaseBundleNumber: Comparable {
  enum Field {
    case marketing
    case build
  }

  private static let maximumLength = 18
  private let components: (major: Int, minor: Int, patch: Int)
  let text: String

  init?(_ value: String, as field: Field) {
    guard !value.isEmpty, value.utf8.count <= Self.maximumLength else { return nil }
    var parts = value.split(separator: ".", omittingEmptySubsequences: false).makeIterator()
    guard let first = parts.next() else { return nil }
    let middle = parts.next()
    let last = parts.next()
    guard parts.next() == nil, field == .build || last != nil,
      let major = Self.component(first),
      let minor = Self.component(middle ?? "0"),
      let patch = Self.component(last ?? "0")
    else { return nil }
    text = value
    components = (major, minor, patch)
  }

  private static func component(_ digits: Substring) -> Int? {
    guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
      digits.first != "0" || digits.count == 1
    else { return nil }
    return Int(digits)
  }

  static func requireMarketing(_ value: String) -> String {
    guard let version = Self(value, as: .marketing) else {
      releaseFail("invalid marketing version")
    }
    return version.text
  }

  static func == (left: Self, right: Self) -> Bool { left.components == right.components }
  static func < (left: Self, right: Self) -> Bool { left.components < right.components }

  /// Build ordering ignores missing zero components.
  ///
  /// The released artifact must preserve the exact stamp used for store
  /// attachment and extensions.
  func matchesStamp(_ stamp: String?) -> Bool { text == stamp }
}

private func releaseHighestUploadedBuild(
  platform: ReleaseCandidatePlatform,
  marketingVersion: String,
  credentials: ReleaseUploadCredentials?
) -> ReleaseBundleNumber? {
  let targetPlatform = platform == .ios ? "IOS" : "MAC_OS"
  let path =
    "/v1/builds?filter[app]=\(appID())"
    + "&filter[preReleaseVersion.platform]=\(targetPlatform)"
    + "&include=preReleaseVersion"
    + "&fields[builds]=version,preReleaseVersion"
    + "&fields[preReleaseVersions]=version"
    + "&limit=200"
  let (builds, included) = apiAllPages(path, credentials: credentials)
  var marketingByRecord: [String: String] = [:]
  for entry in included where entry["type"] as? String == "preReleaseVersions" {
    if let id = entry["id"] as? String,
      let version = (entry["attributes"] as? [String: Any])?["version"] as? String
    {
      marketingByRecord[id] = version
    }
  }
  var highest: ReleaseBundleNumber?
  for entry in builds {
    guard let attributes = entry["attributes"] as? [String: Any],
      let buildString = attributes["version"] as? String,
      let number = ReleaseBundleNumber(buildString, as: .build)
    else {
      let id = entry["id"] as? String ?? "unknown"
      releaseFail(
        "preflight could not parse build version for \(platform.rawValue) build \(id)")
    }
    if platform == .ios {
      let relationship =
        ((entry["relationships"] as? [String: Any])?["preReleaseVersion"]
        as? [String: Any])?["data"] as? [String: Any]
      let recordID = relationship?["id"] as? String ?? ""
      guard let entryMarketing = marketingByRecord[recordID] else {
        let id = entry["id"] as? String ?? "unknown"
        releaseFail(
          "preflight could not resolve marketing version for iOS build \(buildString) (\(id))")
      }
      guard entryMarketing == marketingVersion else { continue }
    }
    if let current = highest, current >= number { continue }
    highest = number
  }
  return highest
}

private func releasePreflightCandidate(
  _ request: ReleaseCandidateRequest,
  credentials: ReleaseUploadCredentials
) {
  let marketingVersion = request.marketing
  let buildNumber = request.build.text
  let platforms = request.platforms
  for platform in platforms {
    if let highest = releaseHighestUploadedBuild(
      platform: platform, marketingVersion: marketingVersion, credentials: credentials)
    {
      guard request.build > highest else {
        releaseFail(
          "preflight failed for \(platform.rawValue): build \(buildNumber) is not higher than "
            + "previously uploaded build \(highest.text)")
      }
      releaseNote(
        "preflight \(platform.rawValue): \(marketingVersion) (\(buildNumber)) > "
          + "highest uploaded \(highest.text)")
    } else {
      releaseNote(
        "preflight \(platform.rawValue): \(marketingVersion) (\(buildNumber)) "
          + "(no prior builds constraining this train)")
    }
  }
}

/// The app's and every embedded extension's bundle identifier.
private func releaseBundleIdentifiers(inArchive archive: URL) -> [String] {
  let layout = releaseArchiveLayout(at: archive)
  var plists = [layout.appPlist, layout.tokenPlist]
  if layout.hasRapp {
    plists.append(layout.rappPlist)
  }
  if layout.hasDiscovery {
    plists.append(layout.discoveryPlist)
  }
  if layout.hasSafari {
    plists.append(layout.safariPlist)
  }
  return plists.compactMap {
    NSDictionary(contentsOf: $0)?["CFBundleIdentifier"] as? String
  }
}

/// Writes one profile where both current Xcode and the older tooling
/// location look for installed profiles.
private func releaseInstallProfile(content: String, uuid: String) {
  guard let blob = Data(base64Encoded: content) else {
    releaseFail("profile \(uuid) did not decode")
  }
  let home = releaseFileManager.homeDirectoryForCurrentUser
  for directory in [
    home.appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles"),
    home.appendingPathComponent("Library/MobileDevice/Provisioning Profiles"),
  ] {
    try? releaseFileManager.createDirectory(
      at: directory, withIntermediateDirectories: true)
    try? blob.write(
      to: directory.appendingPathComponent("\(uuid).mobileprovision"),
      options: .atomic)
    try? blob.write(
      to: directory.appendingPathComponent("\(uuid).provisionprofile"),
      options: .atomic)
  }
}

/// Ensures every bundle in the archive has an ACTIVE App Store
/// profile - registering App IDs and minting profiles for first-time
/// targets - installs them, and returns the export signing map.
///
/// This exists because cloud signing refuses to create a profile for
/// this API key, while the very same key may create one by name.
private func releaseEnsureProfiles(
  archive: URL,
  platform: ReleaseCandidatePlatform,
  credentials: ReleaseUploadCredentials
) -> [String: String] {
  let identifiers = releaseBundleIdentifiers(inArchive: archive)
  let archiveIdentifiers = Set(identifiers)
  let profileType = platform == .ios ? "IOS_APP_STORE" : "MAC_APP_STORE"
  let (profileEntries, includedEntries) = apiAllPages(
    "/v1/profiles?filter[profileType]=\(profileType)&include=bundleId"
      + "&fields[bundleIds]=identifier"
      // bundleId must be listed as a field: naming any fields
      // strips every relationship that is not named with them.
      + "&fields[profiles]=name,uuid,profileState,profileContent,bundleId"
      + "&limit=200",
    credentials: credentials)
  var identifierByRecord: [String: String] = [:]
  for entry in includedEntries
  where entry["type"] as? String == "bundleIds" {
    if let id = entry["id"] as? String,
      let identifier = (entry["attributes"] as? [String: Any])?["identifier"] as? String
    {
      identifierByRecord[id] = identifier
    }
  }
  struct StoredProfile {
    let name: String
    let uuid: String
    let content: String
  }
  var existing: [String: StoredProfile] = [:]
  var usedProfileNames = Set<String>()
  for entry in profileEntries {
    let attributes = entry["attributes"] as? [String: Any] ?? [:]
    let state = attributes["profileState"] as? String ?? ""
    let name = attributes["name"] as? String ?? ""
    if !name.isEmpty { usedProfileNames.insert(name) }
    let uuid = attributes["uuid"] as? String ?? ""
    let content = attributes["profileContent"] as? String ?? ""
    let relationship =
      ((entry["relationships"] as? [String: Any])?["bundleId"]
      as? [String: Any])?["data"] as? [String: Any]
    let record = relationship?["id"] as? String ?? ""
    guard let identifier = identifierByRecord[record],
      archiveIdentifiers.contains(identifier),
      state == "ACTIVE", !uuid.isEmpty, !content.isEmpty
    else { continue }
    existing[identifier] = StoredProfile(name: name, uuid: uuid, content: content)
  }

  var certificateID: String?
  func distributionCertificate() -> String {
    if let certificateID { return certificateID }
    let certificates =
      api(
        "GET", "/v1/certificates?filter[certificateType]=DISTRIBUTION&limit=1",
        credentials: credentials)["data"] as? [[String: Any]] ?? []
    guard let id = certificates.first?["id"] as? String else {
      releaseFail("the team has no Apple Distribution certificate")
    }
    certificateID = id
    return id
  }

  func ensureBundleRecord(_ identifier: String) -> String {
    let matches =
      api(
        "GET", "/v1/bundleIds?filter[identifier]=\(identifier)",
        credentials: credentials)["data"] as? [[String: Any]] ?? []
    if let record = matches.first(where: {
      ($0["attributes"] as? [String: Any])?["identifier"] as? String == identifier
    })?["id"] as? String {
      return record
    }
    let name = identifier.map { $0.isLetter || $0.isNumber ? $0 : " " }
      .reduce(into: "") { $0.append($1) }
    let created = api(
      "POST", "/v1/bundleIds",
      body: [
        "data": [
          "type": "bundleIds",
          "attributes": [
            "identifier": identifier, "name": name, "platform": "UNIVERSAL",
          ],
        ]
      ],
      credentials: credentials)
    guard let record = (created["data"] as? [String: Any])?["id"] as? String else {
      releaseFail("registering the App ID \(identifier) returned no record")
    }
    releaseNote("registered App ID \(identifier)")
    return record
  }

  var map: [String: String] = [:]
  for identifier in identifiers {
    if let profile = existing[identifier] {
      releaseInstallProfile(content: profile.content, uuid: profile.uuid)
      map[identifier] = profile.name
      releaseNote("App Store profile present for \(identifier)")
      continue
    }
    let record = ensureBundleRecord(identifier)
    let baseName = "RefineID \(platform == .ios ? "iOS" : "Mac") App Store \(identifier)"
    let profileName =
      usedProfileNames.contains(baseName)
      ? "\(baseName) \(Int(Date().timeIntervalSince1970))"
      : baseName
    usedProfileNames.insert(profileName)
    let created = api(
      "POST", "/v1/profiles",
      body: [
        "data": [
          "type": "profiles",
          "attributes": [
            "name": profileName,
            "profileType": profileType,
          ],
          "relationships": [
            "bundleId": ["data": ["type": "bundleIds", "id": record]],
            "certificates": [
              "data": [
                ["type": "certificates", "id": distributionCertificate()]
              ]
            ],
          ],
        ]
      ],
      credentials: credentials)
    guard
      let attributes = (created["data"] as? [String: Any])?["attributes"]
        as? [String: Any],
      let name = attributes["name"] as? String,
      let uuid = attributes["uuid"] as? String,
      let content = attributes["profileContent"] as? String
    else {
      releaseFail("creating the profile for \(identifier) returned no content")
    }
    releaseInstallProfile(content: content, uuid: uuid)
    map[identifier] = name
    releaseNote("minted App Store profile for \(identifier)")
  }
  return map
}

private func releaseWriteExportOptions(
  to destination: URL,
  platform: ReleaseCandidatePlatform,
  upload: Bool,
  provisioningProfiles: [String: String]? = nil
) {
  let source =
    releaseRepositoryRoot
    .appendingPathComponent("Config/ExportOptions-AppStore.plist")
  var options = releasePlist(at: source)
  if upload {
    options["destination"] = "upload"
  }
  // Named profiles the key just assured sign deterministically;
  // automatic signing cannot mint one for a first-time target.
  if let provisioningProfiles {
    options["signingStyle"] = "manual"
    options["signingCertificate"] = "Apple Distribution"
    if platform == .macos {
      options["installerSigningCertificate"] = "3rd Party Mac Developer Installer"
    }
    options["provisioningProfiles"] = provisioningProfiles
  }
  do {
    let data = try PropertyListSerialization.data(
      fromPropertyList: options,
      format: .xml,
      options: 0
    )
    try data.write(to: destination, options: .atomic)
  } catch {
    releaseFail("could not write \(destination.path): \(error.localizedDescription)")
  }
}

/// Parse the full request before looking up credentials or invoking any build tools.
private struct ReleaseCandidateRequest {
  enum Operation: String {
    case preflight
    case candidate
  }

  private enum UploadChoice {
    case local
    case upload
  }

  let platforms: [ReleaseCandidatePlatform]
  let upload: Bool
  let marketing: String
  let build: ReleaseBundleNumber

  init(_ operation: Operation, arguments: [String]) {
    var selection: [ReleaseCandidatePlatform]?
    var override: String?
    var uploadChoice: UploadChoice?
    var options = arguments.makeIterator()
    while let argument = options.next() {
      switch argument {
      case "ios", "macos", "all":
        guard selection == nil else {
          releaseFail("\(operation.rawValue) accepts one of ios, macos, or all")
        }
        if let platform = ReleaseCandidatePlatform(rawValue: argument) {
          selection = [platform]
        } else {
          selection = ReleaseCandidatePlatform.allCases
        }
      case "--build-number":
        guard override == nil else { releaseFail("duplicate --build-number") }
        guard let value = options.next(), !value.isEmpty, !value.hasPrefix("--") else {
          releaseFail("missing value for --build-number")
        }
        override = value
      case "--upload", "--no-upload":
        guard operation == .candidate else {
          releaseFail("unknown preflight argument: \(argument)")
        }
        let requested: UploadChoice = argument == "--upload" ? .upload : .local
        if let uploadChoice {
          releaseFail(
            uploadChoice == requested
              ? "duplicate \(argument)" : "cannot combine --upload and --no-upload")
        }
        uploadChoice = requested
      default:
        releaseFail("unknown \(operation.rawValue) argument: \(argument)")
      }
    }
    let version = releaseCalendarVersion()
    guard let number = ReleaseBundleNumber(override ?? version.build, as: .build) else {
      releaseFail("invalid build number. See the release runbook for accepted versions.")
    }
    marketing = ReleaseBundleNumber.requireMarketing(version.marketing)
    build = number
    platforms = selection ?? ReleaseCandidatePlatform.allCases
    upload = uploadChoice == .upload
  }
}

private func releasePreflightCommand(_ arguments: [String]) {
  let request = ReleaseCandidateRequest(.preflight, arguments: arguments)
  releasePreflightCandidate(request, credentials: releaseUploadCredentials())
}

private func releaseCandidate(_ arguments: [String]) {
  let request = ReleaseCandidateRequest(.candidate, arguments: arguments)
  let upload = request.upload
  let platforms = request.platforms
  let marketingVersion = request.marketing
  let buildNumber = request.build.text

  let status = releaseRun(
    "/usr/bin/git",
    ["status", "--porcelain"],
    currentDirectory: releaseRepositoryRoot,
    capture: true
  ).stdout
  guard status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
    releaseFail("the working tree is dirty; commit the exact release candidate first")
  }

  let commit = releaseRun(
    "/usr/bin/git",
    ["rev-parse", "--short", "HEAD"],
    currentDirectory: releaseRepositoryRoot,
    capture: true
  ).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

  let credentials =
    upload
    ? releaseUploadCredentials()
    : releaseUploadCredentialsIfAvailable()
  if let credentials {
    releasePreflightCandidate(request, credentials: credentials)
  }
  let outputRoot = releaseTestFlightBuildRoot
  do {
    try releaseFileManager.createDirectory(
      at: outputRoot,
      withIntermediateDirectories: true
    )
  } catch {
    releaseFail("could not create \(outputRoot.path): \(error.localizedDescription)")
  }

  print(
    "Candidate \(marketingVersion) (\(buildNumber)), commit \(commit), "
      + (upload ? "upload enabled" : "local export only")
  )
  for platform in platforms {
    let archive = outputRoot.appendingPathComponent(
      "RefineID-\(platform.rawValue).xcarchive"
    )
    let exportDirectory = outputRoot.appendingPathComponent("export-\(platform.rawValue)")
    let exportOptions = outputRoot.appendingPathComponent(
      "ExportOptions-\(platform.rawValue).plist"
    )
    for disposable in [archive, exportDirectory, exportOptions]
    where releaseFileManager.fileExists(atPath: disposable.path) {
      do {
        try releaseFileManager.removeItem(at: disposable)
      } catch {
        releaseFail(
          "could not remove \(disposable.path): \(error.localizedDescription)"
        )
      }
    }

    print("Archiving \(platform.rawValue)...")
    releaseRun(
      "/usr/bin/xcodebuild",
      [
        "archive",
        "-project", "RefineID.xcodeproj",
        "-scheme", "RefineID",
        "-configuration", "TestFlight",
        "-destination", platform.destination,
        "-archivePath", archive.path,
        "MARKETING_VERSION=\(marketingVersion)",
        "CURRENT_PROJECT_VERSION=\(buildNumber)",
        "CLANG_ENABLE_CODE_COVERAGE=NO",
        "-quiet",
      ] + releaseSigningArguments(),
      currentDirectory: releaseRepositoryRoot
    )

    inspectReleaseArchive(
      archive,
      expectedMarketingVersion: marketingVersion,
      expectedBuildNumber: buildNumber)
    var provisioningProfiles: [String: String]?
    if let credentials {
      provisioningProfiles = releaseEnsureProfiles(
        archive: archive, platform: platform, credentials: credentials)
    }
    releaseWriteExportOptions(
      to: exportOptions,
      platform: platform,
      upload: upload,
      provisioningProfiles: provisioningProfiles)

    var exportArguments = [
      "-exportArchive",
      "-archivePath", archive.path,
      "-exportPath", exportDirectory.path,
      "-exportOptionsPlist", exportOptions.path,
      "-allowProvisioningUpdates",
      "-quiet",
    ]
    if let credentials {
      exportArguments += [
        "-authenticationKeyPath", credentials.privateKeyPath,
        "-authenticationKeyID", credentials.keyID,
        "-authenticationKeyIssuerID", credentials.issuerID,
      ]
    }
    print(upload ? "Uploading \(platform.rawValue)..." : "Exporting \(platform.rawValue)...")
    releaseRun(
      "/usr/bin/xcodebuild",
      exportArguments,
      currentDirectory: releaseRepositoryRoot
    )
    if upload {
      print("Syncing App Store metadata and screenshots for \(platform.rawValue)...")
      _ = ensureVersion(platform.rawValue, marketingVersion)
      pushMetadata(platform.rawValue, marketingVersion)
      pushScreenshots(platform.rawValue, marketingVersion)
      releaseSpawnWhatToTestMonitor(
        platform: platform, version: marketingVersion, buildNumber: buildNumber)
    }
  }
  print("Candidate complete: \(marketingVersion) (\(buildNumber)), commit \(commit)")
}

// MARK: - App Store screenshots

/// One store locale: the folder App Store Connect reads, and the language
/// and region the app is captured in.
///
/// A raw capture is named by its
/// language.
private struct StoreLocale {
  let folder: String
  let language: String
  let region: String
}

private let storeLocales = [
  StoreLocale(folder: "fi", language: "fi", region: "fi_FI"),
  StoreLocale(folder: "en-US", language: "en", region: "en_US"),
  StoreLocale(folder: "sv", language: "sv", region: "sv_SE"),
]

/// One screen the store shows: the raw capture it is composed from, and
/// the demonstration state the app is launched into for it.
///
/// Every state
/// is a virtual card, so no capture reads a real card or a real holder.
private struct StoreScreen {
  let asset: String
  let arguments: [String]
}

/// The size of an image, in pixels.
private struct StorePixelSize: Equatable, CustomStringConvertible {
  let width: Int
  let height: Int

  var description: String { "\(width)x\(height)" }
}

/// The simulator one platform is captured on, found by its name and
/// created when missing.
///
/// Its own device, so a capture never touches the
/// simulators used for testing.
private struct StoreSimulator {
  let name: String
  let deviceType: String
}

/// A platform in the store: its display type, the size App Store Connect
/// takes for it, and its screens in store order.
private enum StorePlatform: String, CaseIterable {
  case ios
  case ipad
  case macos

  // Independent upload checks for the displays selected in
  // Metadata/screenshots/README.md. App Store Connect screenshot specifications:
  // https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications
  private typealias Display = (name: String, width: Int, height: Int)
  private static let desktop: Display = (name: "APP_DESKTOP", width: 2880, height: 1800)
  private static let phone: Display = (name: "APP_IPHONE_67", width: 1290, height: 2796)
  private static let tablet: Display = (name: "APP_IPAD_PRO_3GEN_129", width: 2048, height: 2732)

  private var display: Display {
    switch self {
    case .macos: Self.desktop
    case .ios: Self.phone
    case .ipad: Self.tablet
    }
  }

  var displayType: String { display.name }
  var storeSize: StorePixelSize { StorePixelSize(width: display.width, height: display.height) }

  var screens: [StoreScreen] {
    switch self {
    case .macos:
      [
        StoreScreen(asset: "window-card", arguments: ["--virtual-card", "activated-reader"]),
        StoreScreen(
          asset: "window-signing",
          arguments: ["--virtual-card", "activated-reader", "--open-document-signing"]),
      ]
    case .ios:
      [
        StoreScreen(
          asset: "iphone-main",
          arguments: ["--virtual-card", "registered-nfc", "--mock-remote-connected"]),
        StoreScreen(
          asset: "iphone-documents",
          arguments: ["--virtual-card", "registered-nfc", "--open-document-signing"]),
      ]
    case .ipad:
      [
        StoreScreen(
          asset: "ipad-main",
          arguments: ["--virtual-card", "activated-reader", "--mock-remote-connected"]),
        StoreScreen(
          asset: "ipad-documents",
          arguments: ["--virtual-card", "activated-reader", "--open-document-signing"]),
      ]
    }
  }

  /// The simulator that captures this platform, whose screen is the
  /// store size itself; nil for the Mac, captured as a window.
  var simulator: StoreSimulator? {
    switch self {
    case .macos:
      nil
    case .ios:
      StoreSimulator(
        name: "RefineID Store iPhone",
        deviceType: "com.apple.CoreSimulator.SimDeviceType.iPhone-16-Plus")
    case .ipad:
      StoreSimulator(
        name: "RefineID Store iPad",
        deviceType: "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-12-9-inch-6th-generation-16GB")
    }
  }
}

private let storeScope = "capture-screenshots"
private let storeBuildRoot = releaseTemporaryBuildRoot.appendingPathComponent("store-screenshots")
private let storeScreenshots = storeBuildRoot.appendingPathComponent("output")
private let storeAssets = storeScreenshots.appendingPathComponent("assets")
private let storeComposer = releaseRepositoryRoot.appendingPathComponent(
  "Scripts/generate-store-screenshots.swift")
private let storeVirtualCardArgument = "--virtual-card"

/// A screen counts as settled once this many captures a second apart hold
/// the same pixels, and it gets this many captures to get there.
private let storeSettleInterval: TimeInterval = 1
private let storeStillCaptures = 3
private let storeSettleAttempts = 30

/// A capture shows content once anything differs between its top and
/// bottom tenths: a launch screen is one colour there.
///
/// Every eighth pixel
/// of every eighth row is looked at.
private let storeContentBandDivisor = 10
private let storeContentSampleStride = 8

/// Permit a cold Debug launch or a new PlugInKit registration to settle.
///
/// Query at most five times per second while waiting for visible state.
private let macReadinessBudget: TimeInterval = 20
private let macReadinessInterval: TimeInterval = 0.2

/// Normal app termination can wait for RAPP withdrawal.
///
/// Allow five seconds for orderly shutdown and retain the installed app on timeout.
private let macQuitGraceSeconds: TimeInterval = 5

/// A Mac window captured below this many pixels per point was drawn on a
/// display too coarse for the store's canvas.
private let storeMacMinimumScale = 2

/// The smallest window height that is the status window rather than a
/// sliver of the menu bar.
private let storeMacMinimumWindowHeight = 100.0

/// The status bar every simulator capture shows.
private let storeStatusBar = [
  "--time", "9:41",
  "--dataNetwork", "wifi",
  "--wifiMode", "active", "--wifiBars", "3",
  "--cellularMode", "active", "--cellularBars", "4",
  "--batteryState", "charged", "--batteryLevel", "100",
]

/// The Mac's appearance, pinned for the one launch: dark, with standard
/// contrast and transparency whatever this Mac's accessibility settings
/// are, and no saved window state read or written in the container the
/// installed copy shares.
private let storeMacAppearanceArguments = [
  "-AppleInterfaceStyle", "Dark",
  "-increaseContrast", "NO",
  "-reduceTransparency", "NO",
  "-ApplePersistenceIgnoreState", "YES",
]

private let storeUsage =
  "usage: capture-screenshots [--platform macos|ios|ipad|all] [--locale fi|en-US|sv|all]"

/// What every capture launch says beside its screen's own state: no
/// development aids, no motion, and the locale's language and region.
private func storeLaunchArguments(_ screen: StoreScreen, _ locale: StoreLocale) -> [String] {
  screen.arguments + [
    "--hide-diagnostics", "--ui-test-disable-motion",
    "-AppleLanguages", "(\(locale.language))",
    "-AppleLocale", locale.region,
  ]
}

private func storeAsset(_ screen: StoreScreen, _ locale: StoreLocale) -> URL {
  storeAssets.appendingPathComponent("\(screen.asset)-\(locale.language).png")
}

/// Decode a single, complete PNG before examining its pixels.
private func storeImage(_ bytes: Data) -> CGImage? {
  guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
    CGImageSourceGetType(source) == UTType.png.identifier as CFString,
    CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
    let image = CGImageSourceCreateImageAtIndex(
      source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
    CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
  else { return nil }
  return image
}

/// Compare decoded sRGB pixels with an explicit RGBA layout.
///
/// Redraw into packed rows. Source padding and colour models must not
/// change whether the visible pixels are stable or show content.
private struct StoreFrame: Equatable {
  private typealias Pixel = SIMD4<UInt8>
  private static let pixelBytes = MemoryLayout<Pixel>.stride
  private static let layout =
    CGBitmapInfo.byteOrder32Big.rawValue
    | CGImageAlphaInfo.premultipliedLast.rawValue

  private let rgba: Data
  private let bytesPerRow: Int
  private let space: CGColorSpace
  let size: StorePixelSize
  let source: Data

  /// Examine the middle of the frame so system bars alone cannot settle a capture.
  var showsContent: Bool {
    let band = size.height / storeContentBandDivisor
    let reference = pixel(x: 0, y: band)
    for y in stride(from: band, to: size.height - band, by: storeContentSampleStride) {
      for x in stride(from: 0, to: size.width, by: storeContentSampleStride)
      where pixel(x: x, y: y) != reference {
        return true
      }
    }
    return false
  }

  init?(_ bytes: Data) {
    guard let image = storeImage(bytes), image.width > 0, image.height > 0,
      let rgb = CGColorSpace(name: CGColorSpace.sRGB),
      image.width <= Int.max / Self.pixelBytes
    else { return nil }
    let stride = image.width * Self.pixelBytes
    guard image.height <= Int.max / stride else { return nil }
    var samples = Data(count: image.height * stride)
    let drawn = samples.withUnsafeMutableBytes { region -> Bool in
      guard let base = region.baseAddress,
        let context = CGContext(
          data: base, width: image.width, height: image.height, bitsPerComponent: UInt8.bitWidth,
          bytesPerRow: stride, space: rgb, bitmapInfo: Self.layout),
        context.bytesPerRow == stride
      else { return false }
      context.setBlendMode(.copy)
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      context.flush()
      return true
    }
    guard drawn else { return nil }
    size = StorePixelSize(width: image.width, height: image.height)
    source = bytes
    space = rgb
    rgba = samples
    bytesPerRow = stride
  }

  static func == (left: Self, right: Self) -> Bool {
    left.size == right.size && left.rgba == right.rgba
  }

  private func pixel(x: Int, y: Int) -> Pixel {
    let offset = y * bytesPerRow + x * Self.pixelBytes
    return rgba.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Pixel.self) }
  }

  /// Preserve the time through its last stroke.
  ///
  /// A gap wider than any within the localized clock separates the date and app name.
  func removingTabletDate() -> Data? {
    guard size == StorePlatform.ipad.storeSize, storeIPadStatusBarHeight <= size.height else {
      return nil
    }
    let background = pixel(x: 0, y: 0)
    guard background.w == UInt8.max else { return nil }
    let leftEdgeOfIndicators = Int(CGRect(x: 0, y: 0, width: size.width, height: size.height).midX)
    let bar = 0..<storeIPadStatusBarHeight
    func isInk(x: Int, y: Int) -> Bool {
      let sample = pixel(x: x, y: y)
      let difference =
        abs(Int(sample.x) - Int(background.x))
        + abs(Int(sample.y) - Int(background.y))
        + abs(Int(sample.z) - Int(background.z))
      return difference > storeInkThreshold
    }
    let ink = (0..<leftEdgeOfIndicators).filter { x in
      bar.contains { isInk(x: x, y: $0) }
    }
    guard let first = ink.first else { return nil }
    // A later gap between the date and application name cannot stand in
    // for the clock boundary. Budget up to one square per character in
    // the widest localized time, measured against the first digit.
    let digit = (first..<leftEdgeOfIndicators).prefix { x in
      bar.contains { isInk(x: x, y: $0) }
    }
    let rows = bar.filter { y in digit.contains { isInk(x: $0, y: y) } }
    guard let top = rows.first, let bottom = rows.last else { return nil }
    let clockWidthLimit = (top...bottom).count * "09:41 AM".count
    var last = first
    var eraseFrom: Int?
    for column in ink.dropFirst() {
      let gap = (last + 1)..<column
      if gap.count > storeIPadTimeGap {
        guard (first...last).count <= clockWidthLimit else { return nil }
        // Split the empty space between the clusters to retain antialiased
        // clock edges without leaving a faint leading edge of the date.
        let clearBand = CGRect(
          x: gap.lowerBound, y: 0, width: gap.count, height: storeIPadStatusBarHeight)
        eraseFrom = Int(clearBand.midX)
        break
      }
      last = column
    }
    guard let eraseFrom else { return nil }
    var patched = rgba
    patched.withUnsafeMutableBytes { bytes in
      for y in bar {
        for x in eraseFrom..<leftEdgeOfIndicators {
          let offset = y * bytesPerRow + x * Self.pixelBytes
          bytes.storeBytes(of: background, toByteOffset: offset, as: Pixel.self)
        }
      }
    }
    return png(from: patched)
  }

  private func png(from samples: Data) -> Data? {
    let output = NSMutableData()
    guard let provider = CGDataProvider(data: samples as CFData),
      let image = CGImage(
        width: size.width, height: size.height, bitsPerComponent: UInt8.bitWidth,
        bitsPerPixel: Self.pixelBytes * UInt8.bitWidth, bytesPerRow: bytesPerRow,
        space: space, bitmapInfo: CGBitmapInfo(rawValue: Self.layout), provider: provider,
        decode: nil, shouldInterpolate: false, intent: .defaultIntent),
      let destination = CGImageDestinationCreateWithData(
        output, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return output as Data
  }
}

/// Consecutive complete frames must agree on geometry and visible pixels.
private struct StoreCaptureHistory {
  private var previous: StoreFrame?
  private var count = 0

  mutating func record(_ frame: StoreFrame?) -> Bool {
    guard let frame, frame.showsContent else {
      previous = nil
      count = 0
      return false
    }
    count = previous == frame ? count + 1 : 1
    previous = frame
    return count >= storeStillCaptures
  }
}

/// Validate the platform contract and finish any editing before publication.
private enum StoreCaptureTarget {
  case desktop(windowWidth: Double)
  case simulator(StorePlatform)

  func publish(_ frame: StoreFrame, to destination: URL) -> String? {
    let name = destination.lastPathComponent
    let png: Data
    switch self {
    case .desktop(let points):
      guard points > 0, Double(frame.size.width) >= Double(storeMacMinimumScale) * points else {
        return "\(name) is below \(storeMacMinimumScale)x. Capture on a Retina display."
      }
      png = frame.source
    case .simulator(let platform):
      guard platform != .macos, frame.size == platform.storeSize else {
        return "\(name) must be \(platform.storeSize)"
      }
      if platform == .ipad {
        guard let patched = frame.removingTabletDate() else {
          return "\(name) has no recognizable time and date in the status bar"
        }
        png = patched
      } else {
        png = frame.source
      }
    }
    do {
      try releaseFileManager.createDirectory(
        at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      var info = stat()
      if lstat(destination.path, &info) == 0 {
        guard info.st_mode & S_IFMT == S_IFREG else {
          return "refusing to replace non-file \(name)"
        }
      } else if errno != ENOENT {
        return "could not inspect \(name)"
      }
      try png.write(to: destination, options: .atomic)
      return nil
    } catch {
      return "could not save \(name)"
    }
  }
}

/// AppKit updates running-application state when the main run loop turns.
///
/// If the loop has no input sources it can return immediately. Still
/// respect the sampling interval on that thread or on a worker.
private func macSettle(for interval: TimeInterval) {
  let until = ProcessInfo.processInfo.systemUptime + interval
  if Thread.isMainThread { RunLoop.current.run(until: Date(timeIntervalSinceNow: interval)) }
  let remaining = until - ProcessInfo.processInfo.systemUptime
  if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
}

/// Only a key window draws its controls live, so discard inactive frames.
private func storeIsFrontmost(_ pid: pid_t) -> Bool {
  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
}

/// Captures until the screen shows content and holds still, so no image is
/// taken of a launch screen, mid-animation, or before its content arrived.
///
/// A named Mac copy is brought forward before every attempt and must stay
/// frontmost for its frame to count. Answers why it failed, or nil.
private func storeSettledCapture(
  to destination: URL, for target: StoreCaptureTarget,
  frontmost pid: pid_t? = nil, activate: (() -> Void)? = nil,
  capture: (URL) -> Bool
) -> String? {
  let scratch = releaseFileManager.temporaryDirectory
    .appendingPathComponent("refineid-store-\(UUID().uuidString)")
  do {
    try releaseFileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
  } catch {
    return "could not create \(scratch.path): \(error.localizedDescription)"
  }
  defer { try? releaseFileManager.removeItem(at: scratch) }
  var history = StoreCaptureHistory()
  for attempt in 0..<storeSettleAttempts {
    guard !installCancellation.pending else { return "capture interrupted" }
    activate?()
    macSettle(for: storeSettleInterval)
    guard pid.map(storeIsFrontmost) ?? true else {
      history = StoreCaptureHistory()
      continue
    }
    let file = scratch.appendingPathComponent("\(attempt).png")
    guard capture(file) else { return "could not capture \(destination.lastPathComponent)" }
    let frame = autoreleasepool { (try? Data(contentsOf: file)).flatMap(StoreFrame.init) }
    guard !installCancellation.pending else { return "capture interrupted" }
    if history.record(frame), let frame { return target.publish(frame, to: destination) }
  }
  return "\(destination.lastPathComponent) never showed still content"
}

// MARK: Mac window

/// Bound polling by monotonic elapsed time, including the cost of the probe.
private func macReady<Value>(
  by deadline: DispatchTime = .now() + macReadinessBudget,
  active: () -> Bool = { true },
  probe: (DispatchTime) -> Value?
) -> Value? {
  while active(), DispatchTime.now() < deadline {
    if let value = probe(deadline) {
      return DispatchTime.now() < deadline ? value : nil
    }
    if DispatchTime.now() >= deadline { break }
    macSettle(for: macReadinessInterval)
  }
  return nil
}

/// Restrict matching to the current user's executable names.
///
/// The comm column excludes arguments, which can contain bundle paths.
private struct MacProcess {
  let identifier: pid_t
  let executable: String

  var application: NSRunningApplication? {
    guard let app = NSRunningApplication(processIdentifier: identifier),
      app.bundleIdentifier == bundleID,
      app.executableURL?.resolvingSymlinksInPath().path == executable
    else { return nil }
    return app
  }

  init?(_ row: Substring) {
    let columns = row.split(maxSplits: 1, whereSeparator: \.isWhitespace)
    guard let pid = columns.first.flatMap({ pid_t($0) }), pid > 0,
      let path = columns.last?.drop(while: \.isWhitespace), path.hasPrefix("/")
    else { return nil }
    identifier = pid
    executable = String(path)
  }

  init?(launch: NSRunningApplication, in app: URL) {
    guard launch.processIdentifier > 0, launch.bundleIdentifier == bundleID,
      let path = launch.executableURL?.resolvingSymlinksInPath().path,
      path == Self.appPath(app)
    else { return nil }
    identifier = launch.processIdentifier
    executable = path
  }

  static func list(by deadline: DispatchTime = .now() + macReadinessBudget) -> [Self]? {
    guard
      let result = try? releaseExecute(
        "/bin/ps", ["-ww", "-U", String(getuid()), "-o", "pid=,comm="],
        currentDirectory: nil, capture: true, deadline: deadline), result.status == 0
    else { return nil }
    let rows = result.stdout.split(separator: "\n").compactMap(Self.init)
    guard rows.contains(where: { $0.identifier == getpid() }) else { return nil }
    return rows
  }

  static func appPath(_ bundle: URL) -> String {
    bundle.appendingPathComponent("Contents/MacOS/RefineID").resolvingSymlinksInPath().path
  }

  /// Wait for the process event, independent of AppKit's cached run loop state.
  func stop(request: () -> Bool) -> Bool {
    let deadline = DispatchTime.now() + macQuitGraceSeconds
    let exited = DispatchSemaphore(value: 0)
    let watch = DispatchSource.makeProcessSource(
      identifier: identifier, eventMask: .exit, queue: .global())
    watch.setEventHandler { exited.signal() }
    watch.resume()
    defer { watch.cancel() }
    func gone() -> Bool { kill(identifier, 0) != 0 && errno == ESRCH }
    if gone() { return true }
    guard let current = Self.list(by: deadline) else { return false }
    guard current.contains(where: { $0.identifier == identifier && $0.executable == executable })
    else { return gone() }
    guard request() else { return gone() }
    return exited.wait(timeout: deadline) == .success || gone()
  }
}

/// The status window of a process: its largest on-screen window at the
/// normal level, and that window's size in points.
private func storeStatusWindow(of pid: pid_t) -> (id: CGWindowID, width: Double)? {
  let windows =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
  let candidates = windows.compactMap { info -> (id: CGWindowID, width: Double, area: Double)? in
    guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
      (info[kCGWindowLayer as String] as? Int) == 0,
      let number = info[kCGWindowNumber as String] as? CGWindowID,
      let bounds = info[kCGWindowBounds as String] as? [String: Double],
      let width = bounds["Width"], let height = bounds["Height"],
      height >= storeMacMinimumWindowHeight
    else { return nil }
    return (number, width, width * height)
  }
  if let window = candidates.max(by: { $0.area < $1.area }) {
    return (window.id, window.width)
  }
  return nil
}

/// Own the launch from the moment of spawn, including before AppKit is ready.
///
/// A delayed application registration must not outlive the readiness
/// deadline. Keeping the child handle lets cleanup stop that specific
/// instance even if no NSRunningApplication ever appears.
private final class StoreMacChild {
  let process = Process()
  private let finished = DispatchSemaphore(value: 0)

  init?(executable: String, arguments: [String]) {
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let allowed = ["HOME", "USER", "LOGNAME", "TMPDIR", "PATH", "LANG"]
    process.environment = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { [finished] _ in finished.signal() }
    do { try process.run() } catch { return nil }
  }

  func stop() -> Bool {
    guard process.isRunning else { return true }
    let pid = process.processIdentifier
    if NSRunningApplication(processIdentifier: pid)?.terminate() != true && process.isRunning {
      process.terminate()
    }
    if finished.wait(timeout: .now() + macQuitGraceSeconds) == .success { return true }
    guard process.isRunning else { return true }
    kill(pid, SIGKILL)
    return finished.wait(timeout: .now() + macQuitGraceSeconds) == .success
  }
}

/// Launch once and keep the returned instance through capture and cleanup.
///
/// A refused launch confers no ownership. If another copy starts during
/// capture, leave its registrations alone as well.
private func storeWithMacLaunch<Instance>(
  idle: () -> Bool, launch: () -> Instance?,
  capture: (Instance) -> String?, stop: (Instance) -> Bool, unregister: () -> Bool
) -> String? {
  let signals = [SIGINT, SIGTERM, SIGHUP].map { number in
    let previous = signal(number, SIG_IGN)
    let watch = DispatchSource.makeSignalSource(signal: number, queue: .global())
    watch.setEventHandler { installCancellation.request() }
    watch.resume()
    return (number, previous, watch)
  }
  defer {
    for (number, previous, watch) in signals {
      watch.cancel()
      signal(number, previous)
    }
  }
  guard idle() else { return "could not confirm the capture app is stopped" }
  guard !installCancellation.pending, let instance = launch() else {
    return "could not launch the capture app"
  }
  let failure = installCancellation.pending ? "capture interrupted" : capture(instance)
  guard stop(instance) else {
    return (failure.map { $0 + ". " } ?? "") + "Could not stop the capture app."
  }
  guard idle() else {
    return (failure.map { $0 + ". " } ?? "") + "Capture app path is in use."
  }
  guard unregister() else {
    return (failure.map { $0 + ". " } ?? "") + "Could not verify capture app unregistration."
  }
  return failure ?? (installCancellation.pending ? "capture interrupted" : nil)
}

/// Reopen only the launched instance if it has no window to activate.
private func storePresent(_ running: NSRunningApplication) -> Bool {
  let pid = running.processIdentifier
  guard NSRunningApplication(processIdentifier: pid) == running, !running.isTerminated else {
    return false
  }
  if storeStatusWindow(of: pid) == nil {
    let event = NSAppleEventDescriptor.appleEvent(
      withEventClass: kCoreEventClass, eventID: kAEReopenApplication,
      targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
    )
    do {
      _ = try event.sendEvent(options: [.noReply, .neverInteract], timeout: macReadinessBudget)
    } catch { return false }
  }
  return true
}

private func storeCaptureMacWindow(app: URL, arguments: [String], to destination: URL)
  -> String?
{
  guard arguments.contains(storeVirtualCardArgument) else {
    return "a Mac capture launch must carry \(storeVirtualCardArgument)"
  }
  let path = MacProcess.appPath(app)
  let owner = InstallMacLocation(app)
  guard case .application = owner else { return "invalid capture app" }
  return storeWithMacLaunch(
    idle: { MacProcess.list()?.contains(where: { $0.executable == path }) == false },
    launch: { StoreMacChild(executable: path, arguments: arguments) },
    capture: { child in
      let pid = child.process.processIdentifier
      func active() -> Bool { child.process.isRunning && !installCancellation.pending }
      guard
        let running = macReady(
          active: active,
          probe: { _ -> NSRunningApplication? in
            guard let instance = NSRunningApplication(processIdentifier: pid),
              instance.isFinishedLaunching, MacProcess(launch: instance, in: app) != nil
            else { return nil }
            return instance
          }),
        active(), storePresent(running),
        let window = macReady(active: active, probe: { _ in storeStatusWindow(of: pid) })
      else { return "the launched copy showed no window" }
      return storeSettledCapture(
        to: destination, for: .desktop(windowWidth: window.width), frontmost: pid,
        activate: { _ = running.activate() },
        capture: { file in
          guard active(), NSRunningApplication(processIdentifier: pid) == running else {
            return false
          }
          let photo = try? releaseExecute(
            "/usr/sbin/screencapture", ["-x", "-l\(window.id)", file.path],
            currentDirectory: nil, capture: true, deadline: .now() + macReadinessBudget)
          return photo?.status == 0
        })
    },
    stop: { $0.stop() },
    unregister: {
      guard case .application = owner, InstallMacLocation(app) == owner else { return false }
      installUnregister(app)
      return InstallRegistrations(execute: macCommand).absent(app)
    })
}

/// Reject a missing or sub-Retina display before spending time building the Mac app.
private func storeMacDisplayScaleFailure(scale: Double?) -> String? {
  let minimum = Double(storeMacMinimumScale)
  guard let scale, scale.isFinite, scale > 0 else {
    return "no active display found; macOS screenshots require a \(storeMacMinimumScale)x "
      + "Retina display."
  }
  guard scale >= minimum else {
    let observed = scale.rounded() == scale ? "\(Int(scale))" : "\(scale)"
    return "the active display scale is \(observed)x (requires at least "
      + "\(storeMacMinimumScale)x). Switch to a Retina/HiDPI resolution in System Settings > "
      + "Displays before capturing macOS screenshots."
  }
  return nil
}

/// Builds the Mac app and captures every Mac screen in every locale.
///
/// The build is a second copy beside the installed one. Its token
/// extensions are unregistered after each launch so the installed driver stays selected.
private func storeCaptureMac(_ locales: [StoreLocale]) {
  let activeScale = (NSScreen.main ?? NSScreen.screens.first).map { Double($0.backingScaleFactor) }
  if let failure = storeMacDisplayScaleFailure(scale: activeScale) {
    releaseFail(failure)
  }
  guard CGPreflightScreenCaptureAccess() else {
    releaseFail(
      "this terminal may not record the screen. Allow it under System Settings > "
        + "Privacy & Security > Screen & System Audio Recording, then run this again.")
  }
  let derivedData = storeBuildRoot.appendingPathComponent("macos")
  installNote(storeScope, "building Debug for macOS")
  releaseRun(
    "/usr/bin/xcodebuild",
    [
      "-project", "RefineID.xcodeproj",
      "-scheme", "RefineID",
      "-configuration", "Debug",
      "-destination", "platform=macOS,arch=arm64",
      "-derivedDataPath", derivedData.path,
      "CLANG_COVERAGE_MAPPING=NO",
      "ENABLE_CODE_COVERAGE=NO",
      "-quiet",
      "build",
    ] + releaseSigningArguments(),
    currentDirectory: releaseRepositoryRoot)
  let app = derivedData.appendingPathComponent("Build/Products/Debug/\(installMacName)")
  guard releaseIsDirectory(app) else { releaseFail("build produced no \(installMacName)") }
  for locale in locales {
    for screen in StorePlatform.macos.screens {
      let destination = storeAsset(screen, locale)
      if let failure = storeCaptureMacWindow(
        app: app,
        arguments: storeLaunchArguments(screen, locale) + storeMacAppearanceArguments,
        to: destination)
      {
        releaseFail(failure)
      }
      installNote(storeScope, "captured \(destination.lastPathComponent)")
    }
  }
}

// MARK: Simulators

private func storeSimulatorListing() -> [[String: Any]] {
  let listing = releaseRun(
    "/usr/bin/xcrun", ["simctl", "list", "devices", "--json"], capture: true)
  guard
    let root = try? JSONSerialization.jsonObject(with: Data(listing.stdout.utf8))
      as? [String: Any],
    let runtimes = root["devices"] as? [String: [[String: Any]]]
  else { releaseFail("could not read the simulator list") }
  return runtimes.filter { $0.key.contains("iOS") }.values.flatMap(\.self)
}

/// The newest iOS runtime that runs a device type.
private func storeRuntime(for deviceType: String) -> String {
  let listing = releaseRun(
    "/usr/bin/xcrun", ["simctl", "list", "runtimes", "--json"], capture: true)
  guard
    let root = try? JSONSerialization.jsonObject(with: Data(listing.stdout.utf8))
      as? [String: Any],
    let runtimes = root["runtimes"] as? [[String: Any]]
  else { releaseFail("could not read the simulator runtimes") }
  let fitting = runtimes.filter { runtime in
    runtime["platform"] as? String == "iOS"
      && runtime["isAvailable"] as? Bool == true
      && (runtime["supportedDeviceTypes"] as? [[String: Any]] ?? []).contains {
        $0["identifier"] as? String == deviceType
      }
  }
  let newest = fitting.max { first, second in
    (first["version"] as? String ?? "")
      .compare(second["version"] as? String ?? "", options: .numeric) == .orderedAscending
  }
  guard let identifier = newest?["identifier"] as? String else {
    releaseFail("no installed iOS runtime runs \(deviceType)")
  }
  return identifier
}

/// Do not uninstall or reconfigure a simulator selected by name alone.
private enum StoreDeviceMatch: Equatable {
  case available(String, wasBooted: Bool)
  case missing
  case unsafe

  init(_ profile: StoreSimulator, in listing: [[String: Any]]) {
    let named = listing.filter { $0["name"] as? String == profile.name }
    if named.isEmpty {
      self = .missing
      return
    }
    guard named.count == 1, let device = named.first, device["isAvailable"] as? Bool == true,
      device["deviceTypeIdentifier"] as? String == profile.deviceType,
      let identifier = device["udid"] as? String, UUID(uuidString: identifier) != nil,
      let state = device["state"] as? String, ["Booted", "Shutdown"].contains(state)
    else {
      self = .unsafe
      return
    }
    self = .available(identifier, wasBooted: state == "Booted")
  }
}

private func storeSimulatorDevice(_ simulator: StoreSimulator) -> (udid: String, wasBooted: Bool) {
  switch StoreDeviceMatch(simulator, in: storeSimulatorListing()) {
  case .available(let identifier, let wasBooted):
    return (identifier, wasBooted)
  case .unsafe:
    releaseFail("ambiguous, mismatched or busy screenshot simulator")
  case .missing:
    break
  }
  installNote(storeScope, "creating the simulator \(simulator.name)")
  let created = releaseRun(
    "/usr/bin/xcrun",
    [
      "simctl", "create", simulator.name, simulator.deviceType,
      storeRuntime(for: simulator.deviceType),
    ],
    capture: true)
  let identifier = created.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
  guard UUID(uuidString: identifier) != nil else { releaseFail("invalid new simulator identifier") }
  return (identifier, false)
}

/// Access to one dedicated screenshot device.
///
/// Complete cleanup before returning errors to the command entry point.
/// Simulators in the rest of the batch are not booted until needed.
private struct StoreSimulatorSession {
  /// A failed probe is not evidence that the old data is gone.
  private enum Installation {
    case present
    case absent
    case unknown
  }

  let identifier: String
  let platform: StorePlatform
  let wasBooted: Bool
  let command: ([String]) -> ReleaseProcessResult?

  static func simctl(_ arguments: [String]) -> ReleaseProcessResult? {
    try? releaseExecute(
      "/usr/bin/xcrun", ["simctl"] + arguments, currentDirectory: nil, capture: true)
  }

  func run(_ arguments: [String]) -> Bool {
    command(arguments)?.status == 0
  }

  private func installation() -> Installation {
    guard let result = command(["listapps", identifier]), result.status == 0,
      let apps = try? PropertyListSerialization.propertyList(
        from: Data(result.stdout.utf8), options: [], format: nil
      ) as? [String: Any]
    else { return .unknown }
    return apps[bundleID] == nil ? .absent : .present
  }

  private func prepareForInstall() -> Bool {
    switch installation() {
    case .absent: true
    case .present: run(["uninstall", identifier, bundleID]) && installation() == .absent
    case .unknown: false
    }
  }

  func capture(
    _ locales: [StoreLocale], app: URL,
    screen: (URL, StorePlatform, String) -> String?
  ) -> String? {
    var launched = false
    let failure = perform(locales, app: app, launched: &launched, screen: screen)
    let stopped = !launched || run(["terminate", identifier, bundleID])
    // A shutdown stops an unresponsive demonstration. Only these dedicated
    // devices may be rebooted, as during the per-locale setup below.
    let shutdown = (wasBooted && stopped) || run(["shutdown", identifier])
    let restored = !wasBooted || run(["bootstatus", identifier, "-b"])
    guard shutdown && restored else {
      return (failure.map { $0 + ". " } ?? "") + "Could not restore the capture simulator."
    }
    return failure
  }

  private func perform(
    _ locales: [StoreLocale], app: URL, launched: inout Bool,
    screen: (URL, StorePlatform, String) -> String?
  ) -> String? {
    guard run(["bootstatus", identifier, "-b"]) else {
      return "could not boot the capture simulator"
    }
    for setting in [
      ["appearance", "dark"], ["increase_contrast", "disabled"], ["content_size", "large"],
    ] {
      guard run(["ui", identifier] + setting) else { return "could not set simulator appearance" }
    }
    // A fresh install starts every capture from the same empty state.
    guard prepareForInstall() else { return "could not confirm a clean capture install" }
    guard run(["install", identifier, app.path]) else { return "could not install the capture app" }
    for locale in locales {
      guard setLocale(locale) else { return "could not configure the simulator locale" }
      launched = false
      for state in platform.screens {
        let arguments = storeLaunchArguments(state, locale)
        guard arguments.contains(storeVirtualCardArgument) else { return "missing virtual card" }
        let launch = ["launch", "--terminate-running-process", identifier, bundleID]
        launched = true
        guard run(launch + arguments) else { return "could not launch the capture app" }
        let destination = storeAsset(state, locale)
        if let failure = screen(destination, platform, identifier) { return failure }
        installNote(storeScope, "captured \(destination.lastPathComponent)")
      }
    }
    return nil
  }

  /// The status bar reads language and region once per boot.
  private func setLocale(_ locale: StoreLocale) -> Bool {
    for write in [
      ["AppleLocale", "-string", locale.region], ["AppleLanguages", "-array", locale.language],
    ] {
      guard run(["spawn", identifier, "defaults", "write", "-g"] + write) else { return false }
    }
    return run(["shutdown", identifier])
      && run(["bootstatus", identifier, "-b"])
      && run(["status_bar", identifier, "override"] + storeStatusBar)
  }
}

/// Builds the app for the simulator and captures every screen of the
/// chosen platforms in every locale.
private func storeCaptureSimulators(_ platforms: [StorePlatform], _ locales: [StoreLocale]) {
  let devices = platforms.compactMap { platform -> StoreSimulatorSession? in
    guard let simulator = platform.simulator else { return nil }
    let device = storeSimulatorDevice(simulator)
    return StoreSimulatorSession(
      identifier: device.udid, platform: platform, wasBooted: device.wasBooted,
      command: StoreSimulatorSession.simctl)
  }
  guard let first = devices.first else { return }
  let derivedData = storeBuildRoot.appendingPathComponent("ios")
  installNote(storeScope, "building Debug for the iOS simulator")
  releaseRun(
    "/usr/bin/xcodebuild",
    [
      "-project", "RefineID.xcodeproj",
      "-scheme", "RefineID",
      "-configuration", "Debug",
      "-destination", "platform=iOS Simulator,id=\(first.identifier)",
      "-derivedDataPath", derivedData.path,
      "CLANG_COVERAGE_MAPPING=NO",
      "ENABLE_CODE_COVERAGE=NO",
      "-quiet",
      "build",
    ],
    currentDirectory: releaseRepositoryRoot)
  let app = derivedData.appendingPathComponent("Build/Products/Debug-iphonesimulator/RefineID.app")
  guard releaseIsDirectory(app) else { releaseFail("build produced no simulator RefineID.app") }
  for device in devices {
    let failure = device.capture(locales, app: app) { destination, platform, identifier in
      storeSettledCapture(to: destination, for: .simulator(platform)) { file in
        device.run(["io", identifier, "screenshot", "--type=png", file.path])
      }
    }
    if let failure { releaseFail(failure) }
  }
}

/// The iPad status bar's height, and the widest gap inside its time ("9:41
/// AM"), in pixels; the gap before the date is wider.
private let storeIPadStatusBarHeight = 54
private let storeIPadTimeGap = 16

/// A pixel that differs from the background by more than this, summed
/// over its three channels, is ink.
private let storeInkThreshold = 60

// MARK: Composition

/// Checks every composed image: the display type's size, no alpha, and one
/// image per screen.
private func storeVerify(_ platforms: [StorePlatform], _ locales: [StoreLocale]) {
  for locale in locales {
    for platform in platforms {
      let folder = storeScreenshots.appendingPathComponent(locale.folder)
        .appendingPathComponent(platform.displayType)
      let images =
        ((try? releaseFileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
        ?? [])
        .filter { $0.pathExtension == "png" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
      guard images.count == platform.screens.count else {
        releaseFail(
          "\(folder.path) holds \(images.count) images for \(platform.screens.count) screens")
      }
      for image in images {
        guard let source = CGImageSourceCreateWithURL(image as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { releaseFail("could not read \(image.path)") }
        let size = StorePixelSize(width: width, height: height)
        guard size == platform.storeSize else {
          releaseFail("\(image.path) is \(size), not \(platform.storeSize)")
        }
        guard properties[kCGImagePropertyHasAlpha] as? Bool != true else {
          releaseFail("\(image.path) has an alpha channel")
        }
        let relative = image.path.replacingOccurrences(
          of: releaseRepositoryRoot.path + "/", with: "")
        installNote(storeScope, "\(relative) \(size)")
      }
    }
  }
}

/// `capture-screenshots`: launches the app in a demonstration state for
/// every chosen platform, screen and locale, captures the raw screens into
/// `<tmp>/store-screenshots/output/assets`, composes the store images and checks them.
private func releaseCaptureScreenshots(_ arguments: [String]) {
  var selectedPlatform: String?
  var selectedLocale: String?
  var remaining = arguments[...]
  while let argument = remaining.popFirst() {
    switch argument {
    case "--platform":
      guard selectedPlatform == nil else { releaseFail("duplicate --platform") }
      guard let value = remaining.popFirst() else {
        releaseFail(storeUsage)
      }
      selectedPlatform = value
    case "--locale":
      guard selectedLocale == nil else { releaseFail("duplicate --locale") }
      guard let value = remaining.popFirst() else { releaseFail(storeUsage) }
      selectedLocale = value
    default:
      releaseFail(storeUsage)
    }
  }
  let platformChoice = selectedPlatform ?? "all"
  let localeChoice = selectedLocale ?? "all"
  let platforms =
    platformChoice == "all"
    ? StorePlatform.allCases : StorePlatform(rawValue: platformChoice).map { [$0] } ?? []
  let locales =
    localeChoice == "all" ? storeLocales : storeLocales.filter { $0.folder == localeChoice }
  guard !platforms.isEmpty, !locales.isEmpty else { releaseFail(storeUsage) }

  installHideFromSpotlight(storeBuildRoot)
  if platforms.contains(.macos) {
    storeCaptureMac(locales)
  }
  storeCaptureSimulators(platforms.filter { $0 != .macos }, locales)
  installNote(storeScope, "composing")
  releaseRun(
    "/usr/bin/xcrun",
    [
      "swift", storeComposer.path,
      "--platform", platformChoice,
      "--locale", localeChoice,
      "--output-dir", storeScreenshots.path,
    ],
    currentDirectory: releaseRepositoryRoot,
    capture: true)
  storeVerify(platforms, locales)
  installNote(storeScope, "done")
}

// MARK: - Version stamp

private struct ReleaseVersion {
  let marketing: String
  let build: String
  let moduleStamp: String
}

/// The calendar version of a build cut now: UTC `YY.M.D` for marketing,
/// whole Unix seconds for `CFBundleVersion` and `YY.M.D.HHMM` for the
/// PKCS#11 module.
///
/// Preflight checks for clock rollback and duplicate builds.
private func releaseCalendarVersion(now: Date = Date()) -> ReleaseVersion {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
  let components = calendar.dateComponents(
    [.year, .month, .day, .hour, .minute],
    from: now
  )
  guard let year = components.year,
    let month = components.month,
    let day = components.day,
    let hour = components.hour,
    let minute = components.minute
  else {
    releaseFail("could not derive the UTC release version")
  }
  let yearsPerCentury = 100
  let marketing = "\(year % yearsPerCentury).\(month).\(day)"
  let epochSeconds = Int(now.timeIntervalSince1970)
  // The bridge reads HHMM as one integer. Preserve zeroes inside the
  // minute field, without a leading zero when the clock is before 01:00.
  let hhmm = hour == 0 ? String(minute) : String(format: "%d%02d", hour, minute)
  let moduleStamp = "\(marketing).\(hhmm)"
  return ReleaseVersion(
    marketing: marketing,
    build: String(epochSeconds),
    moduleStamp: moduleStamp)
}

private let releaseVersionConfig = releaseRepositoryRoot.appendingPathComponent(
  "Version.xcconfig")
private let releaseModuleVersion = releaseRepositoryRoot.appendingPathComponent(
  "PKCS11Bridge/Sources/PKCS11Bridge/ModuleVersion.swift")

private func releaseRead(_ url: URL) -> String {
  guard let text = try? String(contentsOf: url, encoding: .utf8) else {
    releaseFail("could not read \(url.path)")
  }
  return text
}

private func releaseWrite(_ text: String, to url: URL) {
  do {
    try text.write(to: url, atomically: true, encoding: .utf8)
  } catch {
    releaseFail("could not write \(url.path): \(error.localizedDescription)")
  }
}

/// Replaces the one line `pattern` matches, failing when it matches none:
/// a stamp that silently changed nothing would be found at the next release.
private func releaseReplaceLine(
  in text: String, pattern: String, with replacement: String, file: URL
) -> String {
  guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
  else {
    releaseFail("bad stamp pattern \(pattern)")
  }
  let range = NSRange(text.startIndex..., in: text)
  guard regex.numberOfMatches(in: text, range: range) == 1 else {
    releaseFail("stamp did not take in \(file.path); check its version line")
  }
  return regex.stringByReplacingMatches(
    in: text, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
}

/// Writes the version into both files that carry it: the build settings
/// every target inherits, and the PKCS#11 module's compile-time constant,
/// which it reports through the C API and cannot read from a bundle.
private func releaseStampFiles(_ version: ReleaseVersion) {
  let config = releaseReplaceLine(
    in: releaseReplaceLine(
      in: releaseRead(releaseVersionConfig),
      pattern: "^MARKETING_VERSION = .*$",
      with: "MARKETING_VERSION = \(version.marketing)",
      file: releaseVersionConfig),
    pattern: "^CURRENT_PROJECT_VERSION = .*$",
    with: "CURRENT_PROJECT_VERSION = \(version.build)",
    file: releaseVersionConfig)
  let module = releaseReplaceLine(
    in: releaseRead(releaseModuleVersion),
    pattern: "^(\\s*internal static let text = )\".*\"$",
    with: "  internal static let text = \"\(version.moduleStamp)\"",
    file: releaseModuleVersion)
  releaseWrite(config, to: releaseVersionConfig)
  releaseWrite(module, to: releaseModuleVersion)
}

private func releaseReadCommittedVersion() -> (marketing: String, build: String) {
  let text = releaseRead(releaseVersionConfig)
  func extract(_ key: String) -> String {
    for rawLine in text.split(whereSeparator: \.isNewline) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard line.hasPrefix("\(key) =") else { continue }
      let value = line.dropFirst("\(key) =".count).trimmingCharacters(in: .whitespaces)
      if !value.isEmpty { return value }
    }
    releaseFail("\(key) not found in \(releaseVersionConfig.path)")
  }
  return (extract("MARKETING_VERSION"), extract("CURRENT_PROJECT_VERSION"))
}

/// Install stamps are scoped to the operation and restored before every
/// controlled exit, including failures and dispatch-delivered signals.
private let releaseStampLock = NSRecursiveLock()

/// A signal may arrive while the stamp lock protects a staged installation.
///
/// Record cancellation before waiting for that lock so a pending swap
/// can stop. Each invocation has at most one install session.
private final class InstallCancellation: @unchecked Sendable {
  private let lock = NSLock()
  private var cancelled = false

  var pending: Bool { lock.withLock { cancelled } }

  func request() { lock.withLock { cancelled = true } }

  /// Linearize the publication decision with signal delivery.
  func publish(_ operation: () -> InstallPublication) -> InstallPublication {
    lock.withLock {
      guard !cancelled else { return .rejected }
      return operation()
    }
  }
}

private let installCancellation = InstallCancellation()
private let releaseInterruptedExitStatus: Int32 = 130
nonisolated(unsafe) private var releaseStampOriginals: [(URL, Data)] = []
nonisolated(unsafe) private var releaseStampSignals: [DispatchSourceSignal] = []
nonisolated(unsafe) private var releaseStampSignalHandlers: [(Int32, sig_t?)] = []

@discardableResult
private func releaseRestoreStamp() -> Bool {
  releaseStampLock.lock()
  defer { releaseStampLock.unlock() }
  var restored = true
  for (url, bytes) in releaseStampOriginals {
    do {
      try bytes.write(to: url, options: .atomic)
    } catch {
      restored = false
      FileHandle.standardError.write(Data("FAIL: could not restore an install version file\n".utf8))
    }
  }
  releaseStampOriginals = []
  for source in releaseStampSignals { source.cancel() }
  releaseStampSignals = []
  for (interrupt, handler) in releaseStampSignalHandlers { signal(interrupt, handler) }
  releaseStampSignalHandlers = []
  return restored
}

private func releaseStampForInstall() -> ReleaseVersion {
  releaseStampLock.lock()
  defer { releaseStampLock.unlock() }
  let version = releaseCalendarVersion()
  if releaseStampOriginals.isEmpty {
    do {
      releaseStampOriginals = try [releaseVersionConfig, releaseModuleVersion].map {
        ($0, try Data(contentsOf: $0))
      }
    } catch {
      releaseFail("could not preserve install version files")
    }
    for interrupt in [SIGINT, SIGTERM, SIGHUP] {
      releaseStampSignalHandlers.append((interrupt, signal(interrupt, SIG_IGN)))
      let source = DispatchSource.makeSignalSource(signal: interrupt, queue: .global())
      source.setEventHandler {
        installCancellation.request()
        releaseStampLock.lock()
        guard !releaseStampOriginals.isEmpty else {
          releaseStampLock.unlock()
          return
        }
        let restored = releaseRestoreStamp()
        releaseStampLock.unlock()
        exit(restored ? releaseInterruptedExitStatus : EXIT_FAILURE)
      }
      source.resume()
      releaseStampSignals.append(source)
    }
  }
  releaseStampFiles(version)
  return version
}

private func releaseWithInstallStamp(
  _ operation: (ReleaseVersion) -> Void
) {
  let version = releaseStampForInstall()
  defer {
    if !releaseRestoreStamp() { exit(EXIT_FAILURE) }
  }
  operation(version)
}

/// `stamp`: writes the version for a release cut by hand, and with
/// `--tag <channel>` tags the current commit once the stamp is committed.
///
/// Tagging is opt-in: a stamp only sets a build number, a tag asserts a
/// commit is a release for a named channel.
private func releaseStamp(_ arguments: [String]) {
  switch ReleaseOperands(arguments) {
  case .one("--dry-run"):
    let version = releaseCalendarVersion()
    print("would stamp \(version.marketing) (\(version.build))")

  case .empty:
    let version = releaseCalendarVersion()
    releaseStampFiles(version)
    print(
      "stamped \(version.marketing) (\(version.build)). Next: review the diff, commit, "
        + "then \(toolName).swift stamp --tag <dev|beta|rc>")

  case .pair("--tag", let channel):
    guard ["dev", "beta", "rc"].contains(channel) else {
      releaseFail("--tag needs a channel: dev, beta or rc")
    }
    let status = releaseRun(
      "/usr/bin/git", ["status", "--porcelain"],
      currentDirectory: releaseRepositoryRoot, capture: true
    ).stdout
    guard status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      releaseFail(
        "working tree is dirty; commit the stamped version first, then run --tag")
    }
    let committed = releaseReadCommittedVersion()
    let tag = "ios-v\(committed.marketing)-\(channel).\(committed.build)"
    releaseRun(
      "/usr/bin/git",
      [
        "tag", "-a", tag, "-m",
        "RefineID \(committed.marketing) (\(committed.build)), \(channel)",
      ],
      currentDirectory: releaseRepositoryRoot)
    print("tagged \(tag). Push it with: git push origin \(tag)")

  default:
    releaseFail("usage: stamp [--dry-run | --tag <dev|beta|rc>]")
  }
}

// MARK: - Signing

/// The xcodebuild arguments every signed build carries.
///
/// With the team API key, Xcode registers any capability the entitlements
/// name on the App ID and regenerates the profile itself, with no Apple ID
/// signed in to Xcode. Without the key, provisioning falls back to the
/// account Xcode has.
private func releaseSigningArguments() -> [String] {
  var arguments = ["-allowProvisioningUpdates"]
  if let credentials = releaseUploadCredentialsIfAvailable() {
    arguments += [
      "-authenticationKeyPath", credentials.privateKeyPath,
      "-authenticationKeyID", credentials.keyID,
      "-authenticationKeyIssuerID", credentials.issuerID,
    ]
  }
  return arguments
}

// MARK: - Installs on this Mac

private let installMacName = "RefineID.app"
private let installMacTarget = URL(fileURLWithPath: "/Applications/RefineID.app")
// Keep install intermediates separate from archives, exports and store screenshots.
private let installBuildRoot = releaseTemporaryBuildRoot.appendingPathComponent("installs")
private let installMacDerivedData = installBuildRoot.appendingPathComponent("install-macos")
private let installLSRegister =
  "/System/Library/Frameworks/CoreServices.framework/Frameworks/"
  + "LaunchServices.framework/Support/lsregister"
/// These are the macOS products in the project's Embed Foundation Extensions
/// phase.
///
/// The discovery extension is embedded only on iOS.
private enum InstallMacExtension: String, CaseIterable {
  case remote = "RefineIDRappTokenExtension"
  case safari = "RefineIDSafariExtension"
  case token = "RefineIDTokenExtension"

  var identifier: String {
    switch self {
    case .token: bundleID + ".token"
    case .remote: bundleID + ".rapp-token"
    case .safari: bundleID + ".safari-extension"
    }
  }

  func bundle(in app: URL) -> URL {
    app.appendingPathComponent("Contents/PlugIns/\(rawValue).appex")
  }
}

private func installNote(_ scope: String, _ message: String) {
  print("\(scope): \(message)")
}

/// Verify the copied bundle before publication as well as the build product.
///
/// A revoked developer certificate prevents launchd from starting the driver.
private func installSignatureError(_ bundle: URL) -> String? {
  guard
    let result = try? releaseExecute(
      "/usr/bin/codesign", ["--verify", "--deep", "--strict", bundle.path],
      currentDirectory: nil, capture: true, deadline: .now() + macReadinessBudget)
  else { return "could not run codesign" }
  if result.status == 0 { return nil }
  if result.combinedOutput.contains("CSSMERR_TP_CERT_REVOKED") {
    return "signing certificate revoked. Issue a new development certificate and try again."
  }
  return "signature verification failed"
}

private func installVerifySignature(_ bundle: URL, scope: String) {
  if let error = installSignatureError(bundle) { releaseFail("\(scope): \(error)") }
  installNote(scope, "signature verified")
}

private func installIdentifier(of bundle: URL) -> String? {
  let manifest = bundle.appendingPathComponent("Contents/Info.plist")
  guard let data = try? Data(contentsOf: manifest),
    let info = try? PropertyListSerialization.propertyList(
      from: data, options: [], format: nil
    ) as? [String: Any]
  else { return nil }
  return info["CFBundleIdentifier"] as? String
}

/// Only mark the build roots used by this invocation before creating products.
///
/// Indexing them would put extra development copies in Spotlight.
private func installHideFromSpotlight(_ directory: URL) {
  try? releaseFileManager.createDirectory(at: directory, withIntermediateDirectories: true)
  releaseFileManager.createFile(
    atPath: directory.appendingPathComponent(".metadata_never_index").path, contents: nil)
}

private func installPlugIns(of bundle: URL) -> [URL] {
  let plugIns = bundle.appendingPathComponent("Contents/PlugIns")
  let entries =
    (try? releaseFileManager.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil))
    ?? []
  return entries.filter { $0.pathExtension == "appex" }.sorted { $0.path < $1.path }
}

private func installUnregister(_ bundle: URL) {
  if releaseFileManager.isExecutableFile(atPath: installLSRegister) {
    macCommand(installLSRegister, ["-u", bundle.path])
  }
  for plugIn in installPlugIns(of: bundle) {
    macCommand("/usr/bin/pluginkit", ["-r", plugIn.path])
  }
}

/// Coordinate the shared version stamp, build products, installed bundle
/// and per-user registries across all checkouts on this Mac.
private final class InstallLease {
  private let descriptor: Int32

  init?(directory: URL) {
    let path = directory.appendingPathComponent("fi.refineid.install.lock").path
    let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { return nil }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      close(fd)
      return nil
    }
    descriptor = fd
  }

  static func reserve(for command: String) -> InstallLease? {
    guard
      [
        "install-devices", "install-macos", "install-ios", "install-nfc-timing", "install-pkcs11",
        "capture-screenshots", "purge-stale-registrations",
      ].contains(command)
    else { return nil }
    guard
      let directory = try? releaseFileManager.url(
        for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true),
      let lease = InstallLease(directory: directory)
    else { releaseFail("local installation or capture is busy or could not be reserved") }
    return lease
  }

  deinit { close(descriptor) }
}

/// Compare physical entries even if a concurrent replacement has an
/// unrelated bundle identifier or is a link.
private struct InstallEntry: Hashable {
  let device: dev_t
  let inode: ino_t

  init?(_ url: URL) {
    var entry = stat()
    guard lstat(url.path, &entry) == 0 else { return nil }
    device = entry.st_dev
    inode = entry.st_ino
  }
}

private enum InstallPublication {
  case committed
  case needsRecovery
  case rejected
  case restored

  /// Put back a racing replacement only while both entries still match
  /// the observed exchange.
  ///
  /// Preserve both on any further change.
  static func exchange(
    staged: URL, candidate: InstallEntry,
    target: URL, previous: InstallMacLocation
  ) -> Self {
    let mode = UInt32(previous == .vacant ? RENAME_EXCL : RENAME_SWAP)
    guard renamex_np(staged.path, target.path, mode) == 0 else { return .rejected }
    guard InstallEntry(target) == candidate else { return .needsRecovery }
    let displaced = InstallEntry(staged)
    if InstallMacLocation(staged) == previous { return .committed }
    guard let displaced, InstallEntry(target) == candidate, InstallEntry(staged) == displaced,
      renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0,
      InstallEntry(staged) == candidate, InstallEntry(target) == displaced
    else { return .needsRecovery }
    return .restored
  }
}

/// Remember the exact directory the operator is replacing.
///
/// A symlink, unrelated copy or a transient error must never count as a vacant path.
private enum InstallMacLocation: Equatable {
  case application(dev_t, ino_t)
  case unsafe
  case vacant

  init(_ path: URL) {
    var entry = stat()
    guard lstat(path.path, &entry) == 0 else {
      self = errno == ENOENT ? .vacant : .unsafe
      return
    }
    let folder = path.resolvingSymlinksInPath()
    let executable = folder.appendingPathComponent("Contents/MacOS/RefineID")
    let info = folder.appendingPathComponent("Contents/Info.plist")
    guard (entry.st_mode & S_IFMT) == S_IFDIR,
      executable.resolvingSymlinksInPath().path == executable.path,
      info.resolvingSymlinksInPath().path == info.path,
      releaseFileManager.isExecutableFile(atPath: executable.path),
      installIdentifier(of: folder) == bundleID, installExtensionPaths(in: folder) != nil
    else {
      self = .unsafe
      return
    }
    self = .application(entry.st_dev, entry.st_ino)
  }
}

/// Return only validated executable paths inside this physical bundle.
///
/// A previous version can lack an extension. A link, mismatched identifier
/// or unreadable product is never evidence of a process we may stop.
private func installExtensionPaths(in root: URL) -> Set<String>? {
  var paths = Set<String>()
  for product in InstallMacExtension.allCases {
    let bundle = product.bundle(in: root)
    var entry = stat()
    if lstat(bundle.path, &entry) != 0 {
      guard errno == ENOENT else { return nil }
      continue
    }
    let binary = bundle.appendingPathComponent("Contents/MacOS/\(product.rawValue)")
    let info = bundle.appendingPathComponent("Contents/Info.plist")
    guard binary.resolvingSymlinksInPath().path == binary.path,
      info.resolvingSymlinksInPath().path == info.path,
      releaseFileManager.isExecutableFile(atPath: binary.path),
      installIdentifier(of: bundle) == product.identifier
    else { return nil }
    paths.insert(binary.path)
  }
  return paths
}

private func installCompleteApp(_ app: URL) -> Bool {
  let expected = InstallMacExtension.allCases.count
  guard case .application = InstallMacLocation(app),
    installPlugIns(of: app).count == expected
  else { return false }
  return installExtensionPaths(in: app.resolvingSymlinksInPath())?.count == expected
}

/// Claim this invocation's build product before removing it.
///
/// A parallel build may replace the shared product while the app quits.
/// Leave that build untouched, including its Launch Services registrations.
private func installRetireProduct(
  _ built: URL, owner: InstallMacLocation, unregister: (URL) -> Void
) -> Bool {
  guard case .application = owner, InstallMacLocation(built) == owner else { return false }
  unregister(built)
  let retired = built.deletingLastPathComponent().appendingPathComponent(
    ".refineid-installed-\(UUID().uuidString)")
  guard InstallMacLocation(built) == owner,
    renamex_np(built.path, retired.path, UInt32(RENAME_EXCL)) == 0
  else { return false }
  guard InstallMacLocation(retired) == owner else {
    _ = renamex_np(retired.path, built.path, UInt32(RENAME_EXCL))
    return false
  }
  do {
    try releaseFileManager.removeItem(at: retired)
    return true
  } catch { return false }
}

/// Prepare a signed replacement on the same volume before stopping anything.
///
/// Darwin's exclusive rename handles a first installation. An exchange
/// keeps the old app at its original path until the new one can take over.
private func installReplaceApp(
  from built: URL, at target: URL, owner: InstallMacLocation,
  verify: (URL) -> String?, stop: () -> Bool
) -> String? {
  // releaseFail and the signal handlers restore the stamp under this
  // same lock. Neither can exit while a private staging tree is live.
  releaseStampLock.lock()
  var committed = false
  defer {
    if !committed && installCancellation.pending && !releaseStampOriginals.isEmpty {
      exit(releaseRestoreStamp() ? releaseInterruptedExitStatus : EXIT_FAILURE)
    }
    releaseStampLock.unlock()
  }
  let current = InstallMacLocation(target)
  let source = InstallMacLocation(built)
  guard current != .unsafe, case .application = source, current != source, source == owner
  else { return "unexpected application or destination" }
  let scratch = target.deletingLastPathComponent().appendingPathComponent(
    ".refineid-install-\(UUID().uuidString)", isDirectory: true)
  let staged = scratch.appendingPathComponent(installMacName, isDirectory: true)
  do {
    try releaseFileManager.createDirectory(
      at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: S_IRWXU])
  } catch { return "could not create installation staging directory" }
  var clean = true
  defer {
    if clean {
      do { try releaseFileManager.removeItem(at: scratch) } catch {
        installNote("install-macos", "could not remove the temporary installation directory")
      }
    }
  }
  do { try releaseFileManager.copyItem(at: built, to: staged) } catch {
    return "could not stage the replacement app"
  }
  guard installCompleteApp(staged), let candidate = InstallEntry(staged),
    InstallMacLocation(built) == owner
  else { return "incomplete or changed macOS app or extensions" }
  if let error = verify(staged) { return error }
  guard !installCancellation.pending, InstallMacLocation(target) == current, stop(),
    !installCancellation.pending, InstallMacLocation(target) == current,
    InstallEntry(staged) == candidate
  else {
    return "running copy could not stop or installation changed during preparation"
  }
  let outcome = installCancellation.publish {
    InstallPublication.exchange(
      staged: staged, candidate: candidate, target: target, previous: current)
  }
  switch outcome {
  case .committed:
    committed = true
    return nil
  case .restored:
    return "destination changed during installation and has been restored"
  case .rejected:
    return "could not publish the replacement app"
  case .needsRecovery:
    clean = false
    return
      "installation changed during exchange. Inspect \(scratch.lastPathComponent) beside the app."
  }
}

/// Request withdrawal through the installed app's normal quit path.
///
/// Only signal extensions from the same bundle. Refuse replacement if
/// an app or extension still uses an executable about to be exchanged.
private func installStopMacProducts(_ target: URL) -> Bool {
  switch InstallMacLocation(target) {
  case .vacant: return true
  case .unsafe: return false
  case .application: break
  }
  let root = target.resolvingSymlinksInPath()
  let main = root.appendingPathComponent("Contents/MacOS/RefineID").path
  guard let extensions = installExtensionPaths(in: root) else { return false }
  guard let apps = MacProcess.list() else { return false }
  for process in apps where process.executable == main {
    guard process.stop(request: { process.application?.terminate() == true }) else { return false }
  }
  guard let plugins = MacProcess.list() else { return false }
  for process in plugins where extensions.contains(process.executable) {
    guard process.stop(request: { kill(process.identifier, SIGTERM) == 0 }) else { return false }
  }
  return MacProcess.list()?.contains {
    $0.executable == main || extensions.contains($0.executable)
  } == false
}

private func installCardIsInserted() -> Bool {
  releaseRun(
    "/usr/sbin/system_profiler", ["SPSmartCardsDataType"], capture: true, allowFailure: true
  ).stdout.contains("ATR:")
}

/// How long the restarted token watcher gets to mint the inserted card.
private let installTokenRemintSeconds = 25

/// CryptoTokenKit mints a reader card's token once per physical insertion
/// (Documentation/card-transports.md), so a card left in the reader across
/// a driver replacement keeps no token.
///
/// The per-user token watcher reads
/// the slots afresh when it starts: ending it lets launchd start it on the
/// next request, and it mints the card with the new driver.
private func installRemintInsertedCard() {
  installNote("install-macos", "card in the reader; restarting the token watcher to mint it")
  releaseRun(
    "/usr/bin/pkill", ["-U", String(getuid()), "-x", "ctkd"], capture: true, allowFailure: true)
  for _ in 0..<installTokenRemintSeconds {
    sleep(1)
    let tokens = releaseRun(
      "/usr/bin/security", ["list-smartcards"], capture: true, allowFailure: true)
    if tokens.stdout.contains("fi.refineid") {
      installNote("install-macos", "card minted with the new driver")
      return
    }
  }
  installNote("install-macos", "card not minted; re-insert it")
}

/// Verify every expected path in PlugInKit's identifier-specific listing.
///
/// The final tab-separated field is the bundle path. A record for the
/// same identifier in another checkout does not establish readiness.
private func installPendingExtensions(
  in app: URL, query: (String) -> ReleaseProcessResult?
) -> [InstallMacExtension] {
  InstallMacExtension.allCases.filter { product in
    guard let result = query(product.identifier), result.status == 0 else { return true }
    let path = product.bundle(in: app).path
    return !result.stdout.split(separator: "\n").contains { line in
      line.hasSuffix("\t" + path)
    }
  }
}

private func installCheckExtensions() {
  let complete: Void? = macReady { deadline in
    let pending = installPendingExtensions(in: installMacTarget) { identifier in
      try? releaseExecute(
        "/usr/bin/pluginkit", ["-m", "-A", "-D", "-v", "-i", identifier],
        currentDirectory: nil, capture: true, deadline: deadline)
    }
    return pending.isEmpty ? () : nil
  }
  guard complete != nil else {
    releaseFail("install-macos: could not verify all installed extension registrations")
  }
  installNote("install-macos", "verified all installed extension paths in PlugInKit")
}

/// Separate evidence of a conflicting record from permission to remove it.
///
/// A reused path still needs to be reported even if its new occupant
/// cannot safely be unregistered.
private struct InstallRecord: Hashable {
  let path: String
  let identifier: String
  let plugin: InstallMacExtension?
  private let entry: InstallEntry?

  var registry: String {
    if let plugin { return "PlugInKit " + plugin.rawValue }
    return "Launch Services"
  }

  init?(_ path: String, identifier: String, plugin: InstallMacExtension? = nil) {
    guard path.hasPrefix("/"),
      (identifier == bundleID && path.hasSuffix(".app"))
        || (InstallMacExtension.allCases.contains { $0.identifier == identifier }
          && path.hasSuffix(".appex"))
    else { return nil }
    self.identifier = identifier
    self.path = path
    self.plugin = plugin
    entry = InstallEntry(URL(fileURLWithPath: path))
  }

  func belongs(to bundle: URL) -> Bool {
    let candidate = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    let root = bundle.resolvingSymlinksInPath().path
    return candidate == root || candidate.hasPrefix(root + "/")
  }

  func competes(with target: URL) -> Bool {
    guard !belongs(to: target) else { return false }
    let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    return ![path, resolved].contains {
      $0.contains(".xcarchive/") || $0.contains("/CoreSimulator/Devices/")
        || $0 == target.path || $0.hasPrefix(target.path + "/")
    }
  }

  func stillMatches() -> Bool {
    let url = URL(fileURLWithPath: path)
    if entry == nil {
      var details = stat()
      return lstat(path, &details) != 0 && errno == ENOENT
    }
    guard
      let kind = try? releaseFileManager.attributesOfItem(atPath: path)[.type]
        as? FileAttributeType, kind == .typeDirectory
    else { return false }
    return installIdentifier(of: url) == identifier && InstallEntry(url) == entry
  }
}

/// Launch Services lists the path before the identifier within each record.
private func installServiceRecords(in dump: String) -> Set<InstallRecord> {
  let recordSeparator = "--------"
  let pathKey = "path:"
  let identifierKey = "identifier:"
  var path: String?
  var records = Set<InstallRecord>()
  for rawLine in dump.split(separator: "\n", omittingEmptySubsequences: false) {
    let line = String(rawLine)
    if line.hasPrefix(recordSeparator) {
      path = nil
    } else if line.hasPrefix(pathKey) {
      var value = line.dropFirst(pathKey.count).trimmingCharacters(in: .whitespaces)
      if let reference = value.range(of: " (0x", options: .backwards), value.hasSuffix(")") {
        value = String(value[..<reference.lowerBound])
      }
      path = value
    } else if line.hasPrefix(identifierKey), let recordPath = path {
      let identifier = line.dropFirst(identifierKey.count).trimmingCharacters(in: .whitespaces)
      path = nil
      if let record = InstallRecord(recordPath, identifier: identifier) {
        records.insert(record)
      }
    }
  }
  return records
}

/// Reconcile the two independent registries used by macOS.
///
/// A successful remove can leave a stale record, and a failed remove
/// can mean another process already removed it. Read both registries
/// again before reporting the result. Keep paths out of diagnostics.
private struct InstallRegistrations {
  enum Outcome: Equatable {
    case complete(Int)
    case failed(String)
  }

  let execute: (String, [String]) -> ReleaseProcessResult?

  func purge(keeping target: URL, dryRun: Bool, protected: URL? = nil) -> Outcome {
    guard let before = inventory() else { return .failed("could not inspect the macOS registries") }
    let records = before.filter { $0.competes(with: target) }
    if dryRun { return .complete(records.count) }
    for record in records {
      guard protected.map({ !record.belongs(to: $0) }) ?? true,
        record.competes(with: target), record.stillMatches()
      else { continue }
      if record.plugin != nil {
        _ = execute("/usr/bin/pluginkit", ["-r", record.path])
      } else {
        _ = execute(installLSRegister, ["-u", record.path])
      }
    }
    let installed = InstallMacLocation(target)
    if case .application = installed {
      guard execute(installLSRegister, ["-f", target.path])?.status == 0 else {
        return .failed("could not register the installed application")
      }
    }
    guard let after = inventory(), InstallMacLocation(target) == installed else {
      return .failed("could not verify registration cleanup")
    }
    if case .application = installed,
      !after.contains(where: {
        $0.identifier == bundleID && $0.path == target.path && $0.stillMatches()
      })
    {
      return .failed("installed application missing from Launch Services")
    }
    let remaining = after.filter { $0.competes(with: target) }
    if !remaining.isEmpty {
      let affected = Set(remaining.map(\.registry)).sorted().joined(separator: ", ")
      return .failed("stale registrations remain in " + affected)
    }
    return .complete(records.count)
  }

  func absent(_ app: URL) -> Bool {
    inventory()?.contains { $0.belongs(to: app) } == false
  }

  private func inventory() -> Set<InstallRecord>? {
    guard let dump = execute(installLSRegister, ["-dump"]), dump.status == 0,
      dump.stdout.contains("path:"), dump.stdout.contains("identifier:")
    else { return nil }
    var records = installServiceRecords(in: dump.stdout)
    for product in InstallMacExtension.allCases {
      guard
        let result = execute(
          "/usr/bin/pluginkit", ["-m", "-A", "-D", "-v", "-i", product.identifier]
        ), result.status == 0
      else { return nil }
      for line in result.stdout.split(separator: "\n") where line.contains(product.identifier) {
        guard let tab = line.lastIndex(of: "\t") else { return nil }
        let path = String(line[line.index(after: tab)...])
        guard let record = InstallRecord(path, identifier: product.identifier, plugin: product)
        else { return nil }
        records.insert(record)
      }
    }
    return records
  }
}

@discardableResult
private func macCommand(_ executable: String, _ arguments: [String]) -> ReleaseProcessResult? {
  try? releaseExecute(
    executable, arguments, currentDirectory: nil, capture: true,
    deadline: .now() + macReadinessBudget)
}

private func installPurgeStaleRegistrations(
  scope: String, dryRun: Bool, protected: URL? = nil
) -> String? {
  let registry = InstallRegistrations(execute: macCommand)
  switch registry.purge(keeping: installMacTarget, dryRun: dryRun, protected: protected) {
  case .complete(let count):
    let action = dryRun ? "would unregister" : "unregistered"
    installNote(scope, "\(action) \(count) stale records")
    return nil
  case .failed(let reason):
    return "\(scope): \(reason)"
  }
}

private func installPurgeStaleRegistrationsCommand(_ arguments: [String]) {
  guard arguments.isEmpty || arguments == ["--dry-run"] else {
    releaseFail("usage: purge-stale-registrations [--dry-run]")
  }
  if let error = installPurgeStaleRegistrations(
    scope: "purge-stale-registrations", dryRun: !arguments.isEmpty)
  {
    releaseFail(error)
  }
}

private enum WebEidHostRegistration: String, CaseIterable {
  case chrome = "Chrome"
  case firefox = "Firefox"

  var userDirectory: String {
    switch self {
    case .firefox: "Library/Application Support/Mozilla/NativeMessagingHosts"
    case .chrome: "Library/Application Support/Google/Chrome/NativeMessagingHosts"
    }
  }

  var systemDirectory: String {
    switch self {
    case .firefox: userDirectory
    case .chrome: "Library/Google/Chrome/NativeMessagingHosts"
    }
  }

  // Extension identifiers are assigned by the official add-on stores.
  var allowlist: (key: String, entries: [String]) {
    switch self {
    case .firefox:
      ("allowed_extensions", ["{e68418bc-f2b0-4459-a9ea-3e72b6751b07}"])
    case .chrome:
      ("allowed_origins", ["chrome-extension://ncibgoaomkmdpilpocfeponihegamlic/"])
    }
  }
}

private func installWebEidHost(_ browser: WebEidHostRegistration) {
  let scope = "install-macos"
  let label = browser.rawValue + " Web eID"
  let hostName = "eu.webeid"
  let allowlist = browser.allowlist
  let home = releaseFileManager.homeDirectoryForCurrentUser
  let hostDirectory = home.appendingPathComponent(browser.userDirectory, isDirectory: true)
  let manifestFilename = hostName + ".json"
  let manifest = hostDirectory.appendingPathComponent(manifestFilename)
  let systemManifest = URL(fileURLWithPath: "/", isDirectory: true)
    .appendingPathComponent(browser.systemDirectory, isDirectory: true)
    .appendingPathComponent(manifestFilename)
  guard let host = Bundle(url: installMacTarget)?.executableURL else {
    releaseFail("could not locate the installed Web eID executable")
  }

  let registration: [String: Any] = [
    "name": hostName,
    "description": "RefineID Web eID native application",
    "path": host.path,
    "type": "stdio",
    allowlist.key: allowlist.entries,
  ]
  for location in [systemManifest, manifest] {
    let linkDestination = try? releaseFileManager.destinationOfSymbolicLink(atPath: location.path)
    let isSymbolicLink = linkDestination != nil
    guard !isSymbolicLink else {
      installNote(scope, "\(label) host already belongs to another installation")
      return
    }
    guard releaseFileManager.fileExists(atPath: location.path) else { continue }
    let existing = (try? Data(contentsOf: location)).flatMap {
      try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
    }
    guard existing?["name"] as? String == hostName,
      existing?["path"] as? String == host.path,
      existing?["type"] as? String == "stdio",
      existing?[allowlist.key] as? [String] == allowlist.entries
    else {
      installNote(scope, "\(label) host already belongs to another installation")
      return
    }
  }
  if releaseFileManager.fileExists(atPath: manifest.path) {
    installNote(scope, "\(label) host already registered")
    return
  }
  do {
    try releaseFileManager.createDirectory(at: hostDirectory, withIntermediateDirectories: true)
    let staged = hostDirectory.appendingPathComponent("." + UUID().uuidString)
    defer { try? releaseFileManager.removeItem(at: staged) }
    let bytes = try JSONSerialization.data(
      withJSONObject: registration, options: [.prettyPrinted, .sortedKeys])
    try bytes.write(to: staged, options: .withoutOverwriting)
    try releaseFileManager.linkItem(at: staged, to: manifest)
    installNote(scope, "\(label) host registered")
  } catch {
    installNote(scope, "could not register \(label): \(error.localizedDescription)")
  }
}

/// `install-macos`: builds, verifies and installs RefineID into
/// /Applications.
///
/// Only the installed target and this build's products
/// take part in the replacement.
private func installMacOS(_ arguments: [String], stamp: Bool = true) {
  let configuration: String
  switch ReleaseOperands(arguments) {
  case .empty:
    configuration = "Debug"
  case .one("--check"):
    guard installCompleteApp(installMacTarget) else {
      releaseFail("no complete installation at \(installMacTarget.path)")
    }
    installVerifySignature(installMacTarget, scope: "install-macos")
    installCheckExtensions()
    return
  case .pair("--configuration", let value) where ["Debug", "Profile", "Release"].contains(value):
    configuration = value
  default:
    releaseFail("usage: install-macos [--check | --configuration Debug|Profile|Release]")
  }
  if stamp {
    releaseWithInstallStamp { _ in installMacOS(arguments, stamp: false) }
    return
  }

  installHideFromSpotlight(installMacDerivedData)
  installHideFromSpotlight(installBuildRoot)

  installNote("install-macos", "building \(configuration) for macOS")
  releaseRun(
    "/usr/bin/xcodebuild",
    [
      "-project", "RefineID.xcodeproj",
      "-scheme", "RefineID",
      "-configuration", configuration,
      "-destination", "platform=macOS,arch=arm64",
      "-derivedDataPath", installMacDerivedData.path,
      "REFINEID_BUILD_SOURCE=\(installSourceTag())",
      "CLANG_COVERAGE_MAPPING=NO",
      "ENABLE_CODE_COVERAGE=NO",
      "-quiet",
      "build",
    ] + releaseSigningArguments(),
    currentDirectory: releaseRepositoryRoot)
  let built = installMacDerivedData.appendingPathComponent(
    "Build/Products/\(configuration)/\(installMacName)")
  guard releaseIsDirectory(built) else { releaseFail("build produced no \(installMacName)") }
  let builtIdentity = InstallMacLocation(built)
  installVerifySignature(built, scope: "install-macos")

  let cardInserted = installCardIsInserted()
  installNote("install-macos", "installing to \(installMacTarget.path)")
  // Before commit a signal cancels installation. After commit, finish
  // registration and normal launch before restoring the stamp and exiting.
  releaseStampLock.lock()
  defer {
    if installCancellation.pending {
      exit(releaseRestoreStamp() ? releaseInterruptedExitStatus : EXIT_FAILURE)
    }
    releaseStampLock.unlock()
  }
  if let failure = installReplaceApp(
    from: built, at: installMacTarget, owner: builtIdentity, verify: installSignatureError,
    stop: { installStopMacProducts(installMacTarget) })
  {
    releaseFail(failure)
  }
  let retired = installRetireProduct(built, owner: builtIdentity, unregister: installUnregister)
  if !retired {
    installNote("install-macos", "build product changed or could not be retired")
  }
  installVerifySignature(installMacTarget, scope: "install-macos")

  // Request each registration directly and let the normal launch give
  // Launch Services a second opportunity to discover the extensions.
  for product in InstallMacExtension.allCases {
    macCommand("/usr/bin/pluginkit", ["-a", product.bundle(in: installMacTarget).path])
  }
  let conflict = installPurgeStaleRegistrations(
    scope: "install-macos", dryRun: false, protected: retired ? nil : built)
  WebEidHostRegistration.allCases.forEach(installWebEidHost)
  installNote("install-macos", "launching \(installMacTarget.path)")
  guard macCommand("/usr/bin/open", [installMacTarget.path])?.status == 0 else {
    releaseFail("install-macos: unable to open the installed application")
  }
  installCheckExtensions()
  if let conflict { releaseFail(conflict) }
  if cardInserted { installRemintInsertedCard() }
  installNote("install-macos", "done.")
}

// MARK: - Installs on iPhone and iPad

private struct InstallDevice {
  let identifier: String
  let udid: String
  let name: String
}

/// The connected physical iPhones and iPads, read from devicectl's JSON
/// rather than its table, which is laid out for people.
private func installPhysicalDevices() -> [InstallDevice] {
  let output = releaseFileManager.temporaryDirectory
    .appendingPathComponent("refineid-devices-\(UUID().uuidString).json")
  defer { try? releaseFileManager.removeItem(at: output) }
  releaseRun(
    "/usr/bin/xcrun", ["devicectl", "list", "devices", "--json-output", output.path, "-q"],
    capture: true, allowFailure: true)
  guard let data = try? Data(contentsOf: output),
    let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
    let result = root["result"] as? [String: Any],
    let devices = result["devices"] as? [[String: Any]]
  else { return [] }
  return devices.compactMap { device in
    let hardware = device["hardwareProperties"] as? [String: Any] ?? [:]
    let connection = device["connectionProperties"] as? [String: Any] ?? [:]
    let properties = device["deviceProperties"] as? [String: Any] ?? [:]
    guard hardware["platform"] as? String == "iOS",
      hardware["reality"] as? String == "physical",
      connection["pairingState"] as? String == "paired",
      connection["tunnelState"] as? String != "unavailable",
      let identifier = device["identifier"] as? String,
      let udid = hardware["udid"] as? String
    else { return nil }
    return InstallDevice(
      identifier: identifier, udid: udid, name: properties["name"] as? String ?? identifier)
  }
}

private func installResolveDevice(_ requested: String?, scope: String) -> InstallDevice {
  let devices = installPhysicalDevices()
  if let requested {
    guard
      let match = devices.first(where: {
        [$0.identifier, $0.udid, $0.name].contains(requested)
      })
    else {
      releaseFail("\(scope): no connected iPhone or iPad named or identified \(requested)")
    }
    return match
  }
  guard let first = devices.first else {
    releaseFail("\(scope): no connected iPhone or iPad; pass a device name or identifier")
  }
  installNote(scope, "using \(first.name)")
  return first
}

/// Launches an installed app. A locked device cannot launch anything, and
///
/// that leaves a good install, so it is reported, not failed.
private func installLaunch(
  _ bundleID: String, on device: InstallDevice, scope: String, arguments: [String] = []
) {
  let launch = releaseRun(
    "/usr/bin/xcrun",
    [
      "devicectl", "device", "process", "launch", "--device", device.identifier,
      "--terminate-existing", bundleID,
    ] + arguments,
    capture: true, allowFailure: true)
  if launch.status == 0 {
    installNote(scope, "launched on \(device.name)")
  } else if launch.combinedOutput.contains("Locked") {
    installNote(scope, "installed on \(device.name); not launched because it is locked")
  } else {
    releaseFail("\(scope): launch failed on \(device.name)\n\(launch.combinedOutput)")
  }
}

/// Where this install is built from, for the development title: the
/// branch and commit when the checkout is not a clean main, empty when
/// it is.
///
/// The install's own version stamp is not a change. A store
/// build never carries it.
private func installSourceTag() -> String {
  let branch = releaseRun(
    "/usr/bin/git", ["rev-parse", "--abbrev-ref", "HEAD"],
    currentDirectory: releaseRepositoryRoot, capture: true
  ).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
  let commit = releaseRun(
    "/usr/bin/git", ["rev-parse", "--short", "HEAD"],
    currentDirectory: releaseRepositoryRoot, capture: true
  ).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
  let dirty = !releaseRun(
    "/usr/bin/git",
    [
      "status", "--porcelain", "--untracked-files=no", "--",
      ".", ":!Version.xcconfig", ":!PKCS11Bridge/Sources/PKCS11Bridge/ModuleVersion.swift",
    ],
    currentDirectory: releaseRepositoryRoot, capture: true
  ).stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  if branch == "main", !dirty { return "" }
  return "\(branch)@\(commit)" + (dirty ? "+" : "")
}

/// Builds the optimized diagnostic configuration for one device, installs
/// and launches it.
///
/// The version goes on the command line, which wins over
/// Version.xcconfig, so the device build edits no file.
private func installIOS(
  on device: InstallDevice, version: ReleaseVersion, primeMockCard: Bool
) {
  let scope = "install-ios \(device.name)"
  let configuration = "Profile"
  let derivedData = installBuildRoot.appendingPathComponent("install-ios-\(device.udid)")
  installHideFromSpotlight(installBuildRoot)
  installHideFromSpotlight(derivedData)
  installNote(scope, "building RefineID \(version.marketing) (\(version.build)), \(configuration)")
  releaseRun(
    "/usr/bin/xcodebuild",
    [
      "-project", "RefineID.xcodeproj",
      "-scheme", "RefineID",
      "-configuration", configuration,
      "-destination", "platform=iOS,id=\(device.udid)",
      "-derivedDataPath", derivedData.path,
      "MARKETING_VERSION=\(version.marketing)",
      "CURRENT_PROJECT_VERSION=\(version.build)",
      "REFINEID_BUILD_SOURCE=\(installSourceTag())",
      "CLANG_COVERAGE_MAPPING=NO",
      "ENABLE_CODE_COVERAGE=NO",
      "-quiet",
      "build",
    ] + releaseSigningArguments(),
    currentDirectory: releaseRepositoryRoot)
  let app = derivedData.appendingPathComponent(
    "Build/Products/\(configuration)-iphoneos/RefineID.app")
  releaseRun("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
  releaseRun(
    "/usr/bin/xcrun",
    ["devicectl", "device", "install", "app", "--device", device.identifier, app.path],
    capture: true)
  installUnregister(app)
  try? releaseFileManager.removeItem(at: app)
  installNote(scope, "installed RefineID \(version.marketing) (\(version.build))")
  installLaunch(
    "fi.refineid.ReFineID", on: device, scope: scope,
    arguments: primeMockCard ? ["--prime-mock-card"] : [])
}

/// The iPad simulator a requester runs in: the 13-inch iPad Pro when
/// present, any iPad otherwise.
private func installIPadSimulator() -> String? {
  let listing = releaseRun(
    "/usr/bin/xcrun", ["simctl", "list", "devices", "available", "--json"], capture: true,
    allowFailure: true)
  guard
    let root = try? JSONSerialization.jsonObject(with: Data(listing.stdout.utf8))
      as? [String: Any],
    let runtimes = root["devices"] as? [String: [[String: Any]]]
  else { return nil }
  let iPads = runtimes.filter { $0.key.contains("iOS") }.values.flatMap(\.self)
    .filter { ($0["name"] as? String ?? "").contains("iPad") }
  let preferred =
    iPads.first { ($0["name"] as? String ?? "").contains("iPad Pro 13-inch") } ?? iPads.first
  return preferred?["udid"] as? String
}

/// Focus the exact booted device in Device Hub or the standalone Simulator.
private func installShowSimulator(
  _ simulator: String, open: ([String]) -> Bool
) -> Bool {
  open(["-b", "com.apple.dt.Devices", "devices://device/open?id=" + simulator])
    || open(["-a", "Simulator", "--args", "-CurrentDeviceUDID", simulator])
}

private func installSimulator(_ simulator: String) {
  let scope = "install-simulator"
  let derivedData = installBuildRoot.appendingPathComponent("install-ipad-sim")
  installHideFromSpotlight(installBuildRoot)
  installHideFromSpotlight(derivedData)
  installNote(scope, "building Debug for iPad simulator")
  releaseRun(
    "/usr/bin/xcrun", ["simctl", "boot", simulator], capture: true, allowFailure: true)
  releaseRun(
    "/usr/bin/xcodebuild",
    [
      "-project", "RefineID.xcodeproj",
      "-scheme", "RefineID",
      "-configuration", "Debug",
      "-destination", "platform=iOS Simulator,id=\(simulator)",
      "-derivedDataPath", derivedData.path,
      "REFINEID_BUILD_SOURCE=\(installSourceTag())",
      "CLANG_COVERAGE_MAPPING=NO",
      "ENABLE_CODE_COVERAGE=NO",
      "-quiet",
      "build",
    ],
    currentDirectory: releaseRepositoryRoot)
  let app = derivedData.appendingPathComponent("Build/Products/Debug-iphonesimulator/RefineID.app")
  releaseRun(
    "/usr/bin/xcrun",
    ["simctl", "install", simulator, app.path])
  installUnregister(app)
  try? releaseFileManager.removeItem(at: app)
  releaseRun(
    "/usr/bin/xcrun",
    ["simctl", "launch", "--terminate-running-process", simulator, "fi.refineid.ReFineID"],
    capture: true)
  let shown = installShowSimulator(simulator) { arguments in
    releaseRun("/usr/bin/open", arguments, capture: true, allowFailure: true).status == 0
  }
  installNote(scope, "iPad simulator updated and running")
  if !shown {
    installNote(scope, "Open the booted iPad in Device Hub or Simulator to see the app.")
  }
}

/// `install-ios`: one connected iPhone or iPad, the first one found when
/// none is named.
private func installIOSCommand(_ arguments: [String]) {
  var requested: String?
  var primeMockCard = false
  for argument in arguments {
    switch argument {
    case "--prime-mock-card": primeMockCard = true
    case let name where !name.hasPrefix("-") && requested == nil: requested = name
    default: releaseFail("usage: install-ios [<device name or identifier>] [--prime-mock-card]")
    }
  }
  installIOS(
    on: installResolveDevice(requested, scope: "install-ios"),
    version: releaseCalendarVersion(), primeMockCard: primeMockCard)
}

/// `install-devices`: this Mac, every connected iPhone and iPad, and the
/// iPad simulator, all on one version, built side by side.
///
/// Run after a
/// feature commit so every machine that can run the app matches the tree.
private func installDevices(_ arguments: [String]) {
  var mac = true
  var devices = true
  var simulator = true
  var primeMockCard = false
  for argument in arguments {
    switch argument {
    case "--macos-only": (devices, simulator) = (false, false)
    case "--devices-only": (mac, simulator) = (false, false)
    case "--simulator-only": (mac, devices) = (false, false)
    case "--no-simulator": simulator = false
    case "--prime-mock-card": primeMockCard = true
    default:
      releaseFail(
        "usage: install-devices [--macos-only | --devices-only | --simulator-only | "
          + "--no-simulator] [--prime-mock-card]")
    }
  }
  releaseWithInstallStamp { version in
    print("Installing RefineID \(version.marketing) (\(version.build))")

    var jobs: [() -> Void] = []
    if mac { jobs.append { installMacOS([], stamp: false) } }
    if devices {
      let found = installPhysicalDevices()
      if found.isEmpty { print("install-devices: no connected iPhone or iPad") }
      for device in found {
        jobs.append { installIOS(on: device, version: version, primeMockCard: primeMockCard) }
      }
    }
    if simulator {
      if let iPad = installIPadSimulator() {
        jobs.append { installSimulator(iPad) }
      } else {
        print("install-devices: no iPad simulator available")
      }
    }
    DispatchQueue.concurrentPerform(iterations: jobs.count) { jobs[$0]() }
    print("Installed RefineID \(version.marketing) (\(version.build)) on every selected target.")
  }
}

/// `install-nfc-timing`: the NFC card timing sample in Samples/NFCCardTiming.
///
/// Its project is generated from project.yml, so the YAML stays the source.
private func installNFCTiming(_ arguments: [String]) {
  guard arguments.count <= 1 else {
    releaseFail("usage: install-nfc-timing [<device name or identifier>]")
  }
  let scope = "install-nfc-timing"
  let device = installResolveDevice(arguments.first, scope: scope)
  let sample = releaseRepositoryRoot.appendingPathComponent("Samples/NFCCardTiming")
  let derivedData = installBuildRoot.appendingPathComponent("install-nfc-card-timing")
  installHideFromSpotlight(installBuildRoot)
  installHideFromSpotlight(derivedData)
  releaseRun("/usr/bin/env", ["xcodegen", "generate", "--quiet"], currentDirectory: sample)
  installNote(scope, "building NFCCardTiming (Release) for \(device.name)")
  releaseRun(
    "/usr/bin/xcodebuild",
    [
      "-project", sample.appendingPathComponent("NFCCardTiming.xcodeproj").path,
      "-scheme", "NFCCardTiming",
      "-configuration", "Release",
      "-destination", "platform=iOS,id=\(device.udid)",
      "-derivedDataPath", derivedData.path,
      "-quiet",
      "build",
    ] + releaseSigningArguments(),
    currentDirectory: releaseRepositoryRoot)
  let app = derivedData.appendingPathComponent("Build/Products/Release-iphoneos/NFCCardTiming.app")
  releaseRun("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
  releaseRun(
    "/usr/bin/xcrun",
    ["devicectl", "device", "install", "app", "--device", device.identifier, app.path],
    capture: true)
  installLaunch("fi.refineid.NFCCardTiming", on: device, scope: scope)
}

// MARK: - PKCS#11 module on this Mac

/// `install-pkcs11`: builds the PKCS#11 bridge and installs it to
/// /usr/local/lib, inside ssh-agent's default provider allowlist; /usr/lib
/// is sealed by SIP.
///
/// The same binary is installed under two names, since
/// the module behaves as authentication-only or full by the name it is
/// loaded under. Each copy gets its installed path as install name and an
/// ad-hoc signature, because install_name_tool invalidates the build's.
private func installPKCS11(_ arguments: [String]) {
  let scope = "install-pkcs11"
  let installDirectory = URL(fileURLWithPath: "/usr/local/lib")
  let names = ["librefineid_pkcs11.dylib", "librefineid_pkcs11_sign.dylib"]
  let superseded = ["librefineid_pkcs11_signing.dylib"]
  let package = releaseRepositoryRoot.appendingPathComponent("PKCS11Bridge")
  let scratch = installBuildRoot.appendingPathComponent("spm/PKCS11Bridge")
  let built = scratch.appendingPathComponent("release/libPKCS11Bridge.dylib")
  let primary = installDirectory.appendingPathComponent(names[0])
  let writable = releaseFileManager.isWritableFile(atPath: installDirectory.path)

  func privileged(_ executable: String, _ arguments: [String]) {
    if writable {
      releaseRun(executable, arguments)
    } else {
      releaseRun("/usr/bin/sudo", [executable] + arguments)
    }
  }

  // A missing card is not a failure; the module is still installed.
  func smokeTest() {
    installNote(scope, "smoke test: ssh-keygen -D \(primary.path)")
    let keys = releaseRun(
      "/usr/bin/ssh-keygen", ["-D", primary.path], capture: true, allowFailure: true)
    if keys.status == 0, !keys.stdout.isEmpty {
      print(keys.stdout)
      installNote(scope, "card keys listed")
    } else {
      installNote(
        scope, "no card keys listed; insert the card and run: ssh-keygen -D \(primary.path)")
    }
  }

  switch arguments {
  case ["--check"]:
    for name in names {
      let target = installDirectory.appendingPathComponent(name)
      guard releaseFileManager.fileExists(atPath: target.path) else {
        releaseFail("nothing installed at \(target.path)")
      }
      releaseRun("/usr/bin/codesign", ["--verify", target.path])
      installNote(scope, "installed: \(target.path)")
    }
    smokeTest()
    return
  case []:
    break
  default:
    releaseFail("usage: install-pkcs11 [--check]")
  }

  installHideFromSpotlight(installBuildRoot)
  installNote(scope, "building release")
  releaseRun(
    "/usr/bin/swift", ["build", "-c", "release", "--scratch-path", scratch.path],
    currentDirectory: package)
  guard releaseFileManager.fileExists(atPath: built.path) else {
    releaseFail("build produced no \(built.path)")
  }
  for name in names {
    let target = installDirectory.appendingPathComponent(name)
    let staged = scratch.appendingPathComponent("release/\(name)")
    try? releaseFileManager.removeItem(at: staged)
    do {
      try releaseFileManager.copyItem(at: built, to: staged)
    } catch {
      releaseFail("could not stage \(name): \(error.localizedDescription)")
    }
    releaseRun("/usr/bin/install_name_tool", ["-id", target.path, staged.path])
    releaseRun("/usr/bin/codesign", ["--force", "--sign", "-", staged.path], capture: true)
    releaseRun("/usr/bin/codesign", ["--verify", staged.path])
    if !writable {
      releaseRun("/usr/bin/sudo", ["/usr/bin/install", "-d", "-m", "0755", installDirectory.path])
    }
    privileged("/usr/bin/install", ["-m", "0755", staged.path, target.path])
    installNote(scope, "installed: \(target.path)")
  }
  for name in superseded {
    let target = installDirectory.appendingPathComponent(name)
    guard releaseFileManager.fileExists(atPath: target.path) else { continue }
    installNote(scope, "removing superseded \(target.path)")
    privileged("/bin/rm", ["-f", target.path])
  }
  smokeTest()
  installNote(scope, "done. ssh usage: ssh -o PKCS11Provider=\(primary.path) user@host")
  installNote(
    scope,
    "signing consumers (SunPKCS11/DSS) load: \(installDirectory.appendingPathComponent(names[1]).path)"
  )
}

private func printReleaseManagerUsage() {
  print(
    """
    Usage: Scripts/apple-app-store-connect-release-manager.swift <command> [arguments]

    Local install commands (builds signed with the App Store Connect API key, so
    entitlement capabilities are provisioned without an Apple ID in Xcode):
      install-devices [--macos-only|--devices-only|--simulator-only|--no-simulator] [--prime-mock-card]
          Install one version on this Mac, every connected iPhone and iPad, and the
          iPad simulator. Run after a feature commit.
      install-macos [--check | --configuration Debug|Profile|Release]
          Build, verify and install into /Applications, or check an existing install.
      purge-stale-registrations [--dry-run]
          Unregister stale Launch Services and PlugInKit records for this app.
          Keep all files in place. --dry-run reports the count only.
      install-ios [<device>] [--prime-mock-card]
          Build the optimized diagnostic build for one connected iPhone or iPad.
      install-nfc-timing [<device>]
          Install the NFC card timing sample on one connected device.
      install-pkcs11 [--check]
          Build and install the PKCS#11 module into /usr/local/lib.
      stamp [--dry-run | --tag <dev|beta|rc>]
          Write the calendar version into Version.xcconfig and the PKCS#11 module.
          Installs stamp for the build and restore both files afterwards.

    Local release commands:
      candidate [ios|macos|all] [--upload|--no-upload] [--build-number <n>]
          Archive, inspect, and export a clean-tree candidate. Upload is opt-in.
      preflight [ios|macos|all] [--build-number <n>]
          Verify the candidate build number against App Store Connect history.
      inspect-archive <path-to-xcarchive>
          Apply every reviewed archive gate without uploading or changing App Store state.
      capture-screenshots [--platform macos|ios|ipad|all] [--locale fi|en-US|sv|all]
          Capture every App Store screen from a demonstration launch (Mac window,
          iPhone and iPad simulators) and compose the store images. Default: all.

    App Store Connect commands:
      beta-groups [--json]
          List TestFlight groups with IDs and distribution flags.
      builds <ios|macos>
          List recent TestFlight/App Store builds with version, build number, state, and ID.
      what-to-test <ios|macos> <version> <build>
          Wait for a freshly uploaded build to reach VALID and attach What to Test notes.
      distribute <ios|macos> [<group>] [<build-id>]
          Distribute a processed TestFlight build (default group: Beta).
      beta-info
          Push the app-level TestFlight beta description from Metadata/appstore.json.
      state | submissions | app-id | version <ios|macos> <version>
      get <path> | api <METHOD> <path> [<json>|-]
      add-tester <email> [<group>] | remove-tester <email> [<group>] | invite <email>
      ensure-version <ios|macos> <version> | attach-build <ios|macos> <version> <build-or-id>
      metadata <ios|macos> <version> | app-info | review-contact <ios|macos> <version>
      screenshots <ios|macos> <version> | asset-library | prune-assets [--dry-run]
      age-rating | export-compliance <ios|macos> | pricing | submit <ios|macos> <version>

    Screenshot visibility:
      screenshots updates App Store version assets, not beta build assets.
      TestFlight invitations use the latest approved Ready for Distribution version.
      Draft screenshots and new beta builds do not update invitation screenshots.
      See Documentation/release-runbook.md for sources and verification steps.
    """
  )
}

private let platforms = ["ios": "IOS", "macos": "MAC_OS"]

// The error codes App Store Connect answered with.
private func apiErrorCodes(_ body: [String: Any]) -> [String] {
  (body["errors"] as? [[String: Any]] ?? []).compactMap { $0["code"] as? String }
}

// Prints a response the way a person reads it.
private func printJSON(_ object: [String: Any]) {
  guard !object.isEmpty else { return }
  guard let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
  else {
    releaseFail("could not format JSON response")
  }
  print(String(data: pretty, encoding: .utf8) ?? "")
}

// A request body from an argument, or from stdin when it is "-".
private func readBody(_ argument: String) -> [String: Any] {
  let text =
    argument == "-"
    ? String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    : argument
  guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
    let body = object as? [String: Any]
  else { releaseFail("the body is not a JSON object") }
  return body
}

private func apiPlatform(_ name: String) -> String {
  guard let value = platforms[name] else {
    releaseFail("platform is ios or macos, not '\(name)'")
  }
  return value
}

private func dataArray(_ object: [String: Any]) -> [[String: Any]] {
  object["data"] as? [[String: Any]] ?? []
}

private func appID() -> String {
  let data = dataArray(api("GET", "/v1/apps?filter[bundleId]=\(bundleID)"))
  guard let first = data.first, let id = first["id"] as? String else {
    releaseFail("app \(bundleID) not found on this account")
  }
  return id
}

// The id and version string of the platform's editable version, or nil.
private func findVersion(_ platform: String) -> (id: String, version: String)? {
  let path =
    "/v1/apps/\(appID())/appStoreVersions?filter[platform]=\(platform)"
    + "&filter[appStoreState]=PREPARE_FOR_SUBMISSION,DEVELOPER_REJECTED,REJECTED,METADATA_REJECTED,WAITING_FOR_REVIEW"
    + "&fields[appStoreVersions]=versionString"
  guard let first = dataArray(api("GET", path)).first,
    let id = first["id"] as? String,
    let attributes = first["attributes"] as? [String: Any],
    let version = attributes["versionString"] as? String
  else { return nil }
  return (id, version)
}

// The id of the version for a platform and string, created if absent.
// A platform's one editable version is renamed rather than duplicated.
private func ensureVersion(_ platformName: String, _ version: String) -> String {
  let platform = apiPlatform(platformName)
  if let existing = findVersion(platform) {
    if existing.version == version { return existing.id }
    api(
      "PATCH", "/v1/appStoreVersions/\(existing.id)",
      body: [
        "data": [
          "type": "appStoreVersions", "id": existing.id,
          "attributes": ["versionString": version],
        ]
      ])
    return existing.id
  }
  let created = api(
    "POST", "/v1/appStoreVersions",
    body: [
      "data": [
        "type": "appStoreVersions",
        "attributes": ["platform": platform, "versionString": version],
        "relationships": ["app": ["data": ["type": "apps", "id": appID()]]],
      ]
    ])
  guard let data = created["data"] as? [String: Any], let id = data["id"] as? String else {
    releaseFail("could not create the version")
  }
  return id
}

private func attachBuild(_ platformName: String, _ version: String, _ numberOrID: String) {
  let platform = apiPlatform(platformName)
  let path =
    "/v1/builds?filter[app]=\(appID())&filter[preReleaseVersion.platform]=\(platform)"
    + "&include=preReleaseVersion"
    + "&fields[builds]=version,processingState,expired,preReleaseVersion"
    + "&fields[preReleaseVersions]=version"
    + "&limit=200"
  let (builds, included) = apiAllPages(path)
  var marketingByRecord: [String: String] = [:]
  for entry in included where entry["type"] as? String == "preReleaseVersions" {
    if let id = entry["id"] as? String,
      let marketing = (entry["attributes"] as? [String: Any])?["version"] as? String
    {
      marketingByRecord[id] = marketing
    }
  }
  let matches = builds.filter { entry in
    let id = entry["id"] as? String ?? ""
    let attributes = entry["attributes"] as? [String: Any] ?? [:]
    let buildVersion = attributes["version"] as? String ?? ""
    let relationship =
      ((entry["relationships"] as? [String: Any])?["preReleaseVersion"]
      as? [String: Any])?["data"] as? [String: Any]
    let recordID = relationship?["id"] as? String ?? ""
    let marketing = marketingByRecord[recordID]
    guard marketing == version else { return false }
    return id == numberOrID || buildVersion == numberOrID
  }
  guard matches.count == 1, let build = matches.first, let buildID = build["id"] as? String else {
    if matches.isEmpty {
      releaseFail(
        "build \(numberOrID) for \(platformName) \(version) not found; has it finished processing?")
    }
    releaseFail(
      "multiple builds matched \(numberOrID) for \(platformName) \(version); pass the build ID")
  }
  let attributes = build["attributes"] as? [String: Any] ?? [:]
  guard attributes["processingState"] as? String == "VALID",
    attributes["expired"] as? Bool != true
  else {
    releaseFail("build \(numberOrID) (\(buildID)) is not VALID or has expired")
  }
  let versionID = ensureVersion(platformName, version)
  api(
    "PATCH", "/v1/appStoreVersions/\(versionID)/relationships/build",
    body: ["data": ["type": "builds", "id": buildID]])
  let buildLabel = attributes["version"] as? String ?? numberOrID
  print("attached build \(buildLabel) (\(buildID)) to \(platformName) \(version)")
}

// The submission details, defined in one place - Metadata/appstore.json
// - and the locale map inside it, locale to its fields.
private let metadata: [String: Any] = {
  let url = releaseRepositoryRoot.appendingPathComponent("Metadata/appstore.json")
  guard let data = try? Data(contentsOf: url),
    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  else { releaseFail("could not read Metadata/appstore.json") }
  return json
}()
private let localizations = metadata["localizations"] as? [String: Any] ?? [:]

// The existing localizations of a resource, locale to its id, so a
// push updates what is present and creates what is not.
func existingLocalizations(_ path: String) -> [String: String] {
  var map: [String: String] = [:]
  for entry in dataArray(api("GET", path)) {
    if let attributes = entry["attributes"] as? [String: Any],
      let locale = attributes["locale"] as? String, let id = entry["id"] as? String
    {
      map[locale] = id
    }
  }
  return map
}

// Formats the App Store Connect version copyright using the current UTC year.
func appStoreVersionCopyright(owner: String, now: Date = Date()) -> String {
  let trimmed = owner.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty else {
    releaseFail("copyright is empty in Metadata/appstore.json")
  }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  let year = calendar.component(.year, from: now)
  return "\(year) \(trimmed)"
}

// Create or update each locale's version localization from the JSON.
// The description is the platform's own; the rest is shared.
func pushMetadata(_ platformName: String, _ version: String) {
  let platform = apiPlatform(platformName)
  let versionID = ensureVersion(platformName, version)
  let hasLiveVersion = !dataArray(
    api(
      "GET",
      "/v1/apps/\(appID())/appStoreVersions?filter[platform]=\(platform)&filter[appStoreState]=READY_FOR_SALE&limit=1"
    )
  ).isEmpty
  // Copyright lives on the version itself, not on a localization.
  if let owner = metadata["copyright"] as? String {
    let copyright = appStoreVersionCopyright(owner: owner)
    api(
      "PATCH", "/v1/appStoreVersions/\(versionID)",
      body: [
        "data": [
          "type": "appStoreVersions", "id": versionID,
          "attributes": ["copyright": copyright],
        ]
      ])
    print("  copyright: \(copyright)")
  }
  let existing = existingLocalizations(
    "/v1/appStoreVersions/\(versionID)/appStoreVersionLocalizations?limit=50")
  for locale in localizations.keys.sorted() {
    let entry = localizations[locale] as? [String: Any] ?? [:]
    guard let description = (entry["description"] as? [String: Any])?[platformName] as? String
    else { continue }
    var attributes: [String: Any] = ["description": description]
    if hasLiveVersion,
      let whatsNew = (entry["whatsNew"] as? [String: Any])?[platformName] as? String
        ?? entry["whatsNew"] as? String
    {
      attributes["whatsNew"] = whatsNew
    }
    if let keywords = entry["keywords"] as? String { attributes["keywords"] = keywords }
    // Per platform, like the description: the Mac signs documents
    // and the iPhone does not yet, so one sentence cannot serve both.
    if let promo = (entry["promotionalText"] as? [String: Any])?[platformName] as? String {
      attributes["promotionalText"] = promo
    }
    if let support = metadata["supportUrl"] as? String { attributes["supportUrl"] = support }
    if let marketing = metadata["marketingUrl"] as? String {
      attributes["marketingUrl"] = marketing
    }
    if let id = existing[locale] {
      api(
        "PATCH", "/v1/appStoreVersionLocalizations/\(id)",
        body: [
          "data": [
            "type": "appStoreVersionLocalizations", "id": id,
            "attributes": attributes,
          ]
        ])
      print("  \(locale): updated")
    } else {
      attributes["locale"] = locale
      api(
        "POST", "/v1/appStoreVersionLocalizations",
        body: [
          "data": [
            "type": "appStoreVersionLocalizations", "attributes": attributes,
            "relationships": [
              "appStoreVersion": [
                "data": ["type": "appStoreVersions", "id": versionID]
              ]
            ],
          ]
        ])
      print("  \(locale): created")
    }
  }
}

// The app-level info record that carries name, subtitle and category.
private func appInfoID() -> String {
  let infos = dataArray(api("GET", "/v1/apps/\(appID())/appInfos"))
  for info in infos {
    let state = (info["attributes"] as? [String: Any])?["state"] as? String
    if state == "PREPARE_FOR_SUBMISSION", let id = info["id"] as? String { return id }
  }
  guard let id = infos.first?["id"] as? String else { releaseFail("no app info record") }
  return id
}

// Sets the primary category and each locale's name and subtitle from the
// JSON. All live on the app info record, not on a version.
func pushAppInfo() {
  let infoID = appInfoID()
  guard let name = metadata["name"] as? String, !name.isEmpty else {
    releaseFail("name is missing in Metadata/appstore.json")
  }
  let category = metadata["primaryCategory"] as? String ?? "UTILITIES"
  api(
    "PATCH", "/v1/appInfos/\(infoID)",
    body: [
      "data": [
        "type": "appInfos", "id": infoID,
        "relationships": [
          "primaryCategory": [
            "data": ["type": "appCategories", "id": category]
          ]
        ],
      ]
    ])
  print("primary category: \(category)")
  let existing = existingLocalizations("/v1/appInfos/\(infoID)/appInfoLocalizations?limit=50")
  // The privacy policy URL lives here too, and is per locale: the
  // policy is published in each language at its own address. App
  // Store Connect asks for it on the app record rather than on a
  // version, and a submission without it is refused.
  for locale in localizations.keys.sorted() {
    let entry = localizations[locale] as? [String: Any] ?? [:]
    guard let subtitle = entry["subtitle"] as? String else { continue }
    var attributes: [String: Any] = ["name": name, "subtitle": subtitle]
    if let policy = entry["privacyPolicyUrl"] as? String {
      attributes["privacyPolicyUrl"] = policy
    }
    if let id = existing[locale] {
      api(
        "PATCH", "/v1/appInfoLocalizations/\(id)",
        body: [
          "data": [
            "type": "appInfoLocalizations", "id": id,
            "attributes": attributes,
          ]
        ])
      print("  \(locale): name, subtitle and privacy policy updated")
    } else {
      attributes["locale"] = locale
      api(
        "POST", "/v1/appInfoLocalizations",
        body: [
          "data": [
            "type": "appInfoLocalizations",
            "attributes": attributes,
            "relationships": [
              "appInfo": [
                "data": ["type": "appInfos", "id": infoID]
              ]
            ],
          ]
        ])
      print("  \(locale): name, subtitle and privacy policy created")
    }
  }
}

// Sets the App Review contact and notes on a platform's version, from
// the JSON. No demo account: the app has no login.
func reviewContact(_ platformName: String, _ version: String) {
  let versionID = ensureVersion(platformName, version)
  let review = metadata["review"] as? [String: Any] ?? [:]
  var attributes: [String: Any] = [
    "contactFirstName": review["firstName"] ?? "",
    "contactLastName": review["lastName"] ?? "",
    "contactPhone": review["phone"] ?? "",
    "contactEmail": review["email"] ?? "",
    "demoAccountRequired": false,
  ]
  // Per platform, like the description: the two builds do not have the
  // same screens, and a note listing one that is not there is worse
  // than no note at all in front of a reviewer who cannot get past it.
  if let notes = (review["notes"] as? [String: Any])?[platformName] as? String {
    attributes["notes"] = notes
  }
  let existing =
    api(
      "GET", "/v1/appStoreVersions/\(versionID)/appStoreReviewDetail")["data"] as? [String: Any]
  if let id = existing?["id"] as? String {
    api(
      "PATCH", "/v1/appStoreReviewDetails/\(id)",
      body: [
        "data": ["type": "appStoreReviewDetails", "id": id, "attributes": attributes]
      ])
  } else {
    api(
      "POST", "/v1/appStoreReviewDetails",
      body: [
        "data": [
          "type": "appStoreReviewDetails", "attributes": attributes,
          "relationships": [
            "appStoreVersion": [
              "data": ["type": "appStoreVersions", "id": versionID]
            ]
          ],
        ]
      ])
  }
  print("review contact set for \(platformName) \(version)")
}

// The id and version string of any version matching `version` on `platform`,
// regardless of state (including live READY_FOR_SALE versions), or nil.
// Read-only reporting commands use this; editing commands keep using
// `findVersion` so released versions are never modified.
private func findAnyVersion(_ platform: String, _ version: String) -> (
  id: String, version: String
)? {
  let path =
    "/v1/apps/\(appID())/appStoreVersions?filter[platform]=\(platform)"
    + "&limit=50&fields[appStoreVersions]=versionString"
  for entry in everyPage(path) {
    guard let id = entry["id"] as? String,
      let attributes = entry["attributes"] as? [String: Any],
      let versionString = attributes["versionString"] as? String,
      versionString == version
    else { continue }
    return (id, versionString)
  }
  return nil
}

// Prints a version's identifier, its state and the build attached to it,
// so a release record reads those facts from the platform instead of
// assembling them by hand. Works for any version state, including live.
func versionReport(_ platformName: String, _ version: String) {
  let platform = apiPlatform(platformName)
  guard let found = findAnyVersion(platform, version) else {
    releaseFail("no \(platformName) version \(version)")
  }
  let response = api("GET", "/v1/appStoreVersions/\(found.id)?include=build")
  let versionAttributes =
    ((response["data"] as? [String: Any])?["attributes"] as? [String: Any]) ?? [:]
  let state = versionAttributes["appStoreState"] as? String ?? "unknown"
  print("\(platformName) \(found.version) [\(found.id)] \(state)")
  guard
    let build = (response["included"] as? [[String: Any]])?
      .first(where: { $0["type"] as? String == "builds" }),
    let number = (build["attributes"] as? [String: Any])?["version"] as? String
  else {
    print("  build: none")
    return
  }
  let buildAttributes = build["attributes"] as? [String: Any] ?? [:]
  let processing = buildAttributes["processingState"] as? String ?? "unknown"
  let expired = (buildAttributes["expired"] as? Bool ?? false) ? " expired" : ""
  print("  build: \(number) \(processing)\(expired) [\(build["id"] as? String ?? "none")]")
}

// Sets the TestFlight beta app description of every locale from
// Metadata/appstore.json: the text an invitation and the build's TestFlight
// page show about the app, which is app-level and shared by both platforms.
func pushBetaInfo() {
  let existing = existingLocalizations("/v1/apps/\(appID())/betaAppLocalizations?limit=50")
  for locale in localizations.keys.sorted() {
    let entry = localizations[locale] as? [String: Any] ?? [:]
    guard
      let text = entry["betaDescription"] as? String,
      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      releaseFail("betaDescription is missing in \(locale) in Metadata/appstore.json")
    }
    if let id = existing[locale] {
      api(
        "PATCH", "/v1/betaAppLocalizations/\(id)",
        body: [
          "data": [
            "type": "betaAppLocalizations", "id": id, "attributes": ["description": text],
          ]
        ])
    } else {
      api(
        "POST", "/v1/betaAppLocalizations",
        body: [
          "data": [
            "type": "betaAppLocalizations",
            "attributes": ["locale": locale, "description": text],
            "relationships": ["app": ["data": ["type": "apps", "id": appID()]]],
          ]
        ])
    }
    print("  beta description (\(locale)): set")
  }
}

// Sets the age rating to 4+: every content category at its lowest and
// no unrestricted web access. The declaration is app-level, carried by
// the app info record and shared across platforms.
func pushAgeRating() {
  let declaration = api("GET", "/v1/appInfos/\(appInfoID())/ageRatingDeclaration")
  guard let id = (declaration["data"] as? [String: Any])?["id"] as? String
  else { releaseFail("no age rating declaration on the app info record") }
  let none = "NONE"
  let attributes: [String: Any] = [
    "alcoholTobaccoOrDrugUseOrReferences": none,
    "contests": none,
    "gamblingSimulated": none,
    "medicalOrTreatmentInformation": none,
    "profanityOrCrudeHumor": none,
    "sexualContentGraphicAndNudity": none,
    "sexualContentOrNudity": none,
    "horrorOrFearThemes": none,
    "matureOrSuggestiveThemes": none,
    "violenceCartoonOrFantasy": none,
    "violenceRealistic": none,
    "violenceRealisticProlongedGraphicOrSadistic": none,
    "gunsOrOtherWeapons": none,
    "healthOrWellnessTopics": false,
    "advertising": false,
    "gambling": false,
    "unrestrictedWebAccess": false,
    "ageAssurance": false,
    "lootBox": false,
    "messagingAndChat": false,
    "parentalControls": false,
    "userGeneratedContent": false,
    "socialMedia": false,
  ]
  api(
    "PATCH", "/v1/ageRatingDeclarations/\(id)",
    body: [
      "data": ["type": "ageRatingDeclarations", "id": id, "attributes": attributes]
    ])
  print("age rating 4+ set")
}

// Marks the platform's uploaded build as using no non-exempt encryption
// - the standard exempt answer for an app that only authenticates and
// signs with the card, and does not itself ship an encryption product.
func pushExportCompliance(_ platformName: String) {
  let platform = apiPlatform(platformName)
  guard let versionInfo = findVersion(platform) else {
    releaseFail("no version for \(platformName)")
  }
  let response = api("GET", "/v1/appStoreVersions/\(versionInfo.id)?include=build")
  guard
    let build = (response["included"] as? [[String: Any]])?
      .first(where: { $0["type"] as? String == "builds" }), let buildID = build["id"] as? String
  else { releaseFail("no build attached to \(platformName) \(versionInfo.version)") }
  let usesNonExempt = metadata["usesNonExemptEncryption"] as? Bool ?? false
  // A build that shipped with ITSAppUsesNonExemptEncryption in its
  // Info.plist already carries the answer and cannot be overwritten.
  let current = (build["attributes"] as? [String: Any])?["usesNonExemptEncryption"] as? Bool
  if current == usesNonExempt {
    print("export compliance already exempt on \(platformName) build \(versionInfo.version)")
    return
  }
  api(
    "PATCH", "/v1/builds/\(buildID)",
    body: [
      "data": [
        "type": "builds", "id": buildID,
        "attributes": ["usesNonExemptEncryption": usesNonExempt],
      ]
    ])
  print("export compliance (exempt) set on \(platformName) build \(versionInfo.version)")
}

// Puts the app on the free tier in every territory: a price schedule
// whose base territory carries the zero price point, which the store
// equalizes across all territories.
// Sets the price schedule from the JSON: free, in every territory,
// priced from one base.
//
// The base is the territory Apple leaves alone when it adjusts prices
// elsewhere for tax or exchange rates, and it decides the currency the
// baseline is written in. It is named in the JSON rather than assumed,
// because the sensible base is the seller's own country and the
// default is not.
func pushPricing() {
  guard (metadata["pricing"] as? String) == "free" else {
    releaseFail(
      "only free pricing is supported; 'pricing' says "
        + "\(metadata["pricing"] ?? "nothing")")
  }
  let base = metadata["baseTerritory"] as? String ?? "USA"
  let app = appID()
  let points = dataArray(
    api(
      "GET", "/v1/apps/\(app)/appPricePoints?filter[territory]=\(base)&limit=200"))
  guard
    let freeID = points.first(where: {
      let price = ($0["attributes"] as? [String: Any])?["customerPrice"] as? String
      return price.flatMap(Double.init) == 0
    })?["id"] as? String
  else { releaseFail("no free price point for \(base)") }
  let temporary = "${free-price}"
  api(
    "POST", "/v1/appPriceSchedules",
    body: [
      "data": [
        "type": "appPriceSchedules",
        "relationships": [
          "app": ["data": ["type": "apps", "id": app]],
          "baseTerritory": ["data": ["type": "territories", "id": base]],
          "manualPrices": ["data": [["type": "appPrices", "id": temporary]]],
        ],
      ],
      "included": [
        [
          "type": "appPrices", "id": temporary,
          "relationships": [
            "appPricePoint": ["data": ["type": "appPricePoints", "id": freeID]],
            "territory": ["data": ["type": "territories", "id": base]],
          ],
        ]
      ],
    ])
  print("pricing: free, all territories, based on \(base)")
}

/// Escape terminal controls and backslashes without conflating different values.
private func releaseDisplayField(_ text: String, quoted: Bool = false) -> String {
  var rendered = ""
  for scalar in text.unicodeScalars {
    switch scalar.properties.generalCategory {
    case .control, .format, .lineSeparator, .paragraphSeparator:
      rendered += scalar.escaped(asASCII: true)
    default:
      if scalar == "\\" || (quoted && scalar == "\"") { rendered += "\\" }
      rendered.unicodeScalars.append(scalar)
    }
  }
  return quoted ? "\"\(rendered)\"" : rendered
}

/// Preserve full versions, states, and identifiers in operator reports.
///
/// Each value contributes to its column width. Keep untrusted control
/// characters out of the terminal and never truncate the final field.
private func releaseTable(_ rows: [[String]], quoteNames: Bool = false) -> [String] {
  let cells = rows.map { row in
    row.enumerated().map { index, text in
      releaseDisplayField(text, quoted: quoteNames && index == row.startIndex)
    }
  }
  var widths: [Int: Int] = [:]
  for row in cells {
    for (column, field) in row.enumerated() {
      widths[column] = max(widths[column, default: 0], field.count)
    }
  }
  return cells.map { row in
    let fields = row.enumerated().map { column, field in
      guard column != row.indices.last else { return field }
      let fill = widths[column, default: field.count] - field.count
      return field + String(repeating: " ", count: fill)
    }
    return "  " + fields.joined(separator: " ")
  }
}

private func printReleaseTable(_ rows: [[String]]) {
  for line in releaseTable(rows) { print(line) }
}

/// A submitted date and an item distinguish a submission from an empty
/// review container.
///
/// Print each completed row before requesting the next. A failed later
/// request still exits unsuccessfully.
private func releaseReportSubmissions(_ path: String, fetch: (String) -> [String: Any]) {
  var empty = true
  releasePages(path, fetch: fetch) { entries, _ in
    for entry in entries {
      guard let id = entry["id"] as? String else { releaseFail("submission without identifier") }
      let attributes = entry["attributes"] as? [String: Any] ?? [:]
      let submitted = attributes["submittedDate"] as? String
      var items = 0
      releasePages("/v1/reviewSubmissions/\(id)/items", fetch: fetch) { page, _ in
        items += page.count
      }
      let note = items == 0 && submitted == nil ? " (empty container)" : ""
      printReleaseTable([
        [
          attributes["platform"] as? String ?? "-", attributes["state"] as? String ?? "-",
          "versions=\(items)", "submitted=\(submitted ?? "-")\(note)",
        ]
      ])
      empty = false
    }
  }
  if empty { print("no review submissions") }
}

func submissions() {
  releaseReportSubmissions("/v1/reviewSubmissions?filter[app]=\(appID())") { api("GET", $0) }
}

// Submits a platform's version for App Review. This is the one step that
// leaves the account: it creates the review submission, adds the version
// as its item, and marks it submitted.
func submit(_ platformName: String, _ version: String) {
  let platform = apiPlatform(platformName)
  let versionID = ensureVersion(platformName, version)
  let app = appID()
  let open = dataArray(
    api(
      "GET",
      "/v1/reviewSubmissions?filter[app]=\(app)"
        + "&filter[platform]=\(platform)&filter[state]=READY_FOR_REVIEW,WAITING_FOR_REVIEW"))
  let submissionID: String
  if let id = open.first?["id"] as? String {
    submissionID = id
  } else {
    let created = api(
      "POST", "/v1/reviewSubmissions",
      body: [
        "data": [
          "type": "reviewSubmissions",
          "attributes": ["platform": platform],
          "relationships": ["app": ["data": ["type": "apps", "id": app]]],
        ]
      ])
    guard let id = (created["data"] as? [String: Any])?["id"] as? String
    else { releaseFail("could not create a review submission") }
    submissionID = id
  }
  api(
    "POST", "/v1/reviewSubmissionItems",
    body: [
      "data": [
        "type": "reviewSubmissionItems",
        "relationships": [
          "reviewSubmission": ["data": ["type": "reviewSubmissions", "id": submissionID]],
          "appStoreVersion": ["data": ["type": "appStoreVersions", "id": versionID]],
        ],
      ]
    ])
  api(
    "PATCH", "/v1/reviewSubmissions/\(submissionID)",
    body: [
      "data": [
        "type": "reviewSubmissions", "id": submissionID,
        "attributes": ["submitted": true],
      ]
    ])
  print("submitted \(platformName) \(version) for review")
}

// PUTs one chunk to a reserved upload URL. These are presigned, so they
// carry their own auth in the headers the reservation handed back and
// must not get the API bearer token.
func putChunk(_ operation: [String: Any], _ data: Data) {
  guard let urlString = operation["url"] as? String, let url = URL(string: urlString),
    let offset = operation["offset"] as? Int, let length = operation["length"] as? Int
  else { releaseFail("malformed upload operation") }
  var request = URLRequest(url: url)
  request.httpMethod = operation["method"] as? String ?? "PUT"
  for header in operation["requestHeaders"] as? [[String: Any]] ?? [] {
    if let name = header["name"] as? String, let value = header["value"] as? String {
      request.setValue(value, forHTTPHeaderField: name)
    }
  }
  request.httpBody = data.subdata(in: offset..<(offset + length))
  let semaphore = DispatchSemaphore(value: 0)
  var status = 0
  URLSession.shared.dataTask(with: request) { _, response, _ in
    status = (response as? HTTPURLResponse)?.statusCode ?? 0
    semaphore.signal()
  }.resume()
  semaphore.wait()
  guard httpSuccessStatusRange.contains(status) else {
    releaseFail("HTTP \(status) uploading a screenshot chunk")
  }
}

// The screenshot set for a version localization and display type, its
// existing shots cleared so a re-run replaces rather than appends.
func screenshotSet(localizationID: String, displayType: String) -> String {
  let sets = dataArray(
    api(
      "GET", "/v1/appStoreVersionLocalizations/\(localizationID)/appScreenshotSets"))
  let setID: String
  if let match = sets.first(where: {
    ($0["attributes"] as? [String: Any])?["screenshotDisplayType"] as? String == displayType
  }), let id = match["id"] as? String {
    setID = id
    for shot in dataArray(api("GET", "/v1/appScreenshotSets/\(setID)/appScreenshots")) {
      if let shotID = shot["id"] as? String { api("DELETE", "/v1/appScreenshots/\(shotID)") }
    }
  } else {
    let created = api(
      "POST", "/v1/appScreenshotSets",
      body: [
        "data": [
          "type": "appScreenshotSets",
          "attributes": ["screenshotDisplayType": displayType],
          "relationships": [
            "appStoreVersionLocalization": [
              "data": [
                "type": "appStoreVersionLocalizations",
                "id": localizationID,
              ]
            ]
          ],
        ]
      ])
    guard let id = (created["data"] as? [String: Any])?["id"] as? String
    else { releaseFail("no screenshot set id") }
    setID = id
  }
  return setID
}

// Reserves, uploads and commits one screenshot into a set.
func uploadScreenshot(setID: String, file: URL) {
  guard let data = try? Data(contentsOf: file) else { releaseFail("cannot read \(file.path)") }
  let reservation = api(
    "POST", "/v1/appScreenshots",
    body: [
      "data": [
        "type": "appScreenshots",
        "attributes": ["fileName": file.lastPathComponent, "fileSize": data.count],
        "relationships": [
          "appScreenshotSet": [
            "data": ["type": "appScreenshotSets", "id": setID]
          ]
        ],
      ]
    ])
  guard let reserved = reservation["data"] as? [String: Any], let id = reserved["id"] as? String,
    let operations = (reserved["attributes"] as? [String: Any])?["uploadOperations"]
      as? [[String: Any]]
  else { releaseFail("no upload operations for \(file.lastPathComponent)") }
  for operation in operations { putChunk(operation, data) }
  let checksum = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
  api(
    "PATCH", "/v1/appScreenshots/\(id)",
    body: [
      "data": [
        "type": "appScreenshots", "id": id,
        "attributes": ["uploaded": true, "sourceFileChecksum": checksum],
      ]
    ])
  print("    \(file.lastPathComponent)")
}

// MARK: - App Store asset library

/// How many assets one library listing returns at most.
private let assetLibraryPageLimit = 200

/// How many localizations or placements one relationship listing returns.
private let assetRelationshipPageLimit = 50

/// How many pages of one collection are followed before giving up, so a
/// repeated next link cannot loop forever.
private let assetLibraryMaximumPages = 50

/// An HTTP 404: the resource is gone, which is what a delete wanted.
private let httpNotFoundStatus = 404

/// Every library collection with the names its paths and report use.
private let assetLibraryKinds = [
  (collection: "Images", noun: "Image", list: "images", resource: "appAssetLibraryImages"),
  (collection: "Videos", noun: "Video", list: "videos", resource: "appAssetLibraryVideos"),
]

/// The version states a prune may clear: only a version the store has
/// replaced, which never returns to submission.
///
/// A rejected version keeps
/// its placements because the same record is fixed and resubmitted, and
/// every other state is a page the store shows or is about to show.
private let leftBehindVersionStates: Set<String> = ["REPLACED_WITH_NEW_VERSION"]

/// The asset states that are still becoming something. An asset uploading
///
/// or processing has no placements yet, and deleting it would cut a run
/// short, so it is left alone.
private let inFlightAssetStates: Set<String> = [
  "AWAITING_UPLOAD",
  "UPLOAD_COMPLETE",
  "PROCESSING",
]

/// One asset in the library with the placements that keep it visible.
private struct LibraryAsset {
  let collection: String
  let noun: String
  let id: String
  let name: String
  let state: String
  let placements: [[String: Any]]
}

// The app's one asset library: the container every uploaded image and
// video lives in, wherever it is placed.
private func assetLibraryID() -> String {
  let response = api("GET", "/v1/apps/\(appID())/assetLibrary")
  guard let id = (response["data"] as? [String: Any])?["id"] as? String else {
    releaseFail("the app has no asset library")
  }
  return id
}

// Every entry of a paginated collection, following links.next.
private func everyPage(_ path: String) -> [[String: Any]] {
  var entries: [[String: Any]] = []
  var next: String? = path
  var pages = 0
  while let page = next, !page.isEmpty {
    guard pages < assetLibraryMaximumPages else {
      releaseFail("more than \(assetLibraryMaximumPages) pages at \(path)")
    }
    let response = api("GET", page)
    entries += dataArray(response)
    next = (response["links"] as? [String: Any])?["next"] as? String
    pages += 1
  }
  return entries
}

// The placements that put one asset on an App Store surface.
private func assetPlacements(_ collection: String, _ id: String) -> [[String: Any]] {
  everyPage(
    "/v1/appAssetLibrary\(collection)/\(id)/placements?limit=\(assetRelationshipPageLimit)"
      + "&include=appStoreVersionLocalization"
      + "&fields[appStoreVersionLocalizations]=locale")
}

// Every image and video the library holds, each with its placements.
private func libraryAssets(_ library: String) -> [LibraryAsset] {
  var assets: [LibraryAsset] = []
  for (collection, noun, list, resource) in assetLibraryKinds {
    let path =
      "/v1/appAssetLibraries/\(library)/\(list)?limit=\(assetLibraryPageLimit)"
      + "&fields[\(resource)]=referenceName,state,fileName,specId"
    for entry in everyPage(path) {
      guard let id = entry["id"] as? String else { continue }
      let attributes = entry["attributes"] as? [String: Any] ?? [:]
      let name =
        (attributes["referenceName"] as? String)
        ?? (attributes["fileName"] as? String) ?? "-"
      assets.append(
        LibraryAsset(
          collection: collection, noun: noun, id: id, name: name,
          state: attributes["state"] as? String ?? "-",
          placements: assetPlacements(collection, id)))
    }
  }
  return assets
}

// The App Store version localization a placement points at, or nil when
// it targets a custom product page, an in-app event or a treatment.
private func placementLocalization(_ placement: [String: Any]) -> String? {
  let relationships = placement["relationships"] as? [String: Any]
  let localization = relationships?["appStoreVersionLocalization"] as? [String: Any]
  return (localization?["data"] as? [String: Any])?["id"] as? String
}

// A DELETE whose outcome is the answer, not an error: 404 and a store
// that refuses a locked placement both mean the resource stays as it was.
// Anything else - an expired token, a rate limit, a server fault - ends
// the run, so a partial prune is never reported as a finished one.
private func deleteResource(_ path: String) -> Bool {
  let response = apiResponse("DELETE", path)
  if httpSuccessStatusRange.contains(response.status) {
    return true
  }
  if response.status == httpNotFoundStatus {
    print("    already gone: \(path)")
    return true
  }
  let codes = apiErrorCodes(response.body)
  if codes.contains(where: { $0.hasPrefix("STATE_ERROR") }) {
    print("    the store keeps \(path) (\(codes.joined(separator: ",")))")
    return false
  }
  releaseFail("HTTP \(response.status) on DELETE \(path): \(response.text)")
}

// Prints every asset the library holds and the surface each placement
// reaches, so the keep rule can be checked before anything is removed.
func assetLibrary() {
  let library = assetLibraryID()
  let leftBehind = leftBehindLocalizations()
  let assets = libraryAssets(library)
  print("asset library \(library): \(assets.count) assets")
  for asset in assets {
    guard !asset.placements.isEmpty else {
      print("  \(asset.noun)  \(asset.state)  \(asset.name)  unused")
      continue
    }
    let targets = asset.placements.map { placement -> String in
      let attributes = placement["attributes"] as? [String: Any] ?? [:]
      let type = attributes["placementType"] as? String ?? "-"
      guard let target = placementLocalization(placement) else {
        return "\(type) other surface"
      }
      return leftBehind.contains(target) ? "\(type) \(target) replaced" : "\(type) \(target) shown"
    }
    print("  \(asset.noun)  \(asset.state)  \(asset.name)  \(targets.joined(separator: ", "))")
  }
}

// The localizations whose version the store has left behind: a refused
// submission or a replaced version. Every other version keeps its
// placements, including one this code cannot read and any state added
// after it was written.
private func leftBehindLocalizations() -> Set<String> {
  var leftBehind: Set<String> = []
  var read = 0
  for platform in platforms.values {
    let versions = everyPage(
      "/v1/apps/\(appID())/appStoreVersions?filter[platform]=\(platform)"
        + "&limit=\(assetRelationshipPageLimit)&fields[appStoreVersions]=versionString,appStoreState"
    )
    read += versions.count
    for version in versions {
      guard let versionID = version["id"] as? String,
        let attributes = version["attributes"] as? [String: Any],
        let state = attributes["appStoreState"] as? String,
        leftBehindVersionStates.contains(state)
      else { continue }
      for entry in everyPage(
        "/v1/appStoreVersions/\(versionID)/appStoreVersionLocalizations"
          + "?limit=\(assetRelationshipPageLimit)")
      {
        if let id = entry["id"] as? String { leftBehind.insert(id) }
      }
    }
  }
  print("versions read: \(read), \(leftBehind.count) localizations the store replaced")
  return leftBehind
}

// Removes what the library no longer shows: the placements that point at
// a version the store has left behind, then the images and videos those
// leave unplaced. An asset is deleted only when no placement remains, and
// a store refusal is printed rather than hidden. Dry run prints the same
// targets and counts without deleting.
func pruneAssets(_ dryRun: Bool) {
  let library = assetLibraryID()
  let leftBehind = leftBehindLocalizations()
  var placements = 0
  var assets = 0
  var kept = 0
  for asset in libraryAssets(library) {
    var remaining = asset.placements.count
    for placement in asset.placements {
      guard let id = placement["id"] as? String,
        let target = placementLocalization(placement),
        leftBehind.contains(target)
      else { continue }
      if dryRun {
        print("  would delete placement \(id) on \(target)")
        placements += 1
        remaining -= 1
      } else if deleteResource("/v1/appAssetLibraryPlacements/\(id)") {
        placements += 1
        remaining -= 1
      } else {
        kept += 1
      }
    }
    guard remaining == 0 else { continue }
    guard !inFlightAssetStates.contains(asset.state) else {
      print("  \(asset.noun.lowercased()) \(asset.id) is \(asset.state.lowercased()); kept")
      continue
    }
    if dryRun {
      print("  would delete \(asset.noun.lowercased()) \(asset.id) (\(asset.name))")
      assets += 1
    } else if deleteResource("/v1/appAssetLibrary\(asset.collection)/\(asset.id)") {
      assets += 1
    } else {
      kept += 1
    }
  }
  print(
    "\(dryRun ? "would remove" : "removed") \(assets) assets and \(placements) placements;"
      + " \(kept) the store kept")
}

// Whether a display type belongs to a platform.
//
// The locale folders hold every platform's shots side by side, and a
// version takes only its own: offering a Mac version an iPhone set is
// refused with "Display Type Not Allowed", which aborted the run and
// left the locales after it with nothing.
func platform(_ platformName: String, shows folderName: String) -> Bool {
  switch platformName {
  case "macos":
    folderName.hasPrefix("APP_DESKTOP")
  default:
    folderName.hasPrefix("APP_IPHONE") || folderName.hasPrefix("APP_IPAD")
  }
}

// Uploads every PNG under storeScreenshots/<locale>/<DISPLAY_TYPE>/
// for a platform's version, one screenshot set per display type.
func pushScreenshots(_ platformName: String, _ version: String) {
  print("Uploading App Store version screenshots; TestFlight invitations use the latest approved")
  print("Ready for Distribution version. Draft screenshots do not update TestFlight invitations.")
  let root = storeScreenshots
  let fileManager = releaseFileManager
  guard fileManager.fileExists(atPath: root.path) else {
    releaseFail(
      "No generated screenshots found at \(root.path). Run `Scripts/apple-app-store-connect-release-manager.swift capture-screenshots` first."
    )
  }
  let versionID = ensureVersion(platformName, version)
  let versionLocalizations = existingLocalizations(
    "/v1/appStoreVersions/\(versionID)/appStoreVersionLocalizations?limit=50")
  for (locale, localizationID) in versionLocalizations.sorted(by: { $0.key < $1.key }) {
    let localeDir = root.appendingPathComponent(locale)
    guard
      let displayDirs = try? fileManager.contentsOfDirectory(
        at: localeDir, includingPropertiesForKeys: nil)
    else { continue }
    print("  \(locale):")
    for displayDir in displayDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      let displayType = displayDir.lastPathComponent
      guard platform(platformName, shows: displayType) else { continue }
      let shots =
        ((try? fileManager.contentsOfDirectory(
          at: displayDir, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension.lowercased() == "png" }
        .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
      guard !shots.isEmpty else { continue }
      print("    [\(displayType)]")
      let setID = screenshotSet(localizationID: localizationID, displayType: displayType)
      for shot in shots { uploadScreenshot(setID: setID, file: shot) }
    }
  }
}

// The platform's recent builds with their TestFlight readiness: a build
// is testable once it processes to VALID, and reaches external testers
// once its beta review is APPROVED. Internal testers need only VALID.
func builds(_ platformName: String) {
  let targetPlatform = apiPlatform(platformName)
  let path =
    "/v1/builds?filter[app]=\(appID())&filter[preReleaseVersion.platform]=\(targetPlatform)"
    + "&sort=-uploadedDate&limit=10&include=preReleaseVersion,betaAppReviewSubmission"
    + "&fields[builds]=version,processingState,expired,preReleaseVersion,betaAppReviewSubmission"
    + "&fields[preReleaseVersions]=version&fields[betaAppReviewSubmissions]=betaReviewState"
  let response = api("GET", path)
  var included: [String: [String: Any]] = [:]
  for entry in response["included"] as? [[String: Any]] ?? [] {
    if let type = entry["type"] as? String, let id = entry["id"] as? String {
      included["\(type)/\(id)"] = entry["attributes"] as? [String: Any]
    }
  }
  func related(_ build: [String: Any], _ name: String, _ type: String) -> [String: Any]? {
    let relationship = (build["relationships"] as? [String: Any])?[name] as? [String: Any]
    guard let id = (relationship?["data"] as? [String: Any])?["id"] as? String else { return nil }
    return included["\(type)/\(id)"]
  }
  var rows: [[String]] = []
  for build in dataArray(response) {
    let buildID = build["id"] as? String ?? "-"
    let attributes = build["attributes"] as? [String: Any] ?? [:]
    let marketing =
      related(build, "preReleaseVersion", "preReleaseVersions")?["version"]
      as? String ?? "-"
    let review =
      related(build, "betaAppReviewSubmission", "betaAppReviewSubmissions")?[
        "betaReviewState"] as? String ?? "none"
    let expired = (attributes["expired"] as? Bool ?? false) ? " expired" : ""
    let buildString = attributes["version"] as? String ?? "-"
    rows.append([
      marketing, "build", buildString, attributes["processingState"] as? String ?? "-",
      "beta=\(review)\(expired)", "id=\(buildID)",
    ])
  }
  printReleaseTable(rows)
}

/// Resolve a TestFlight audience from a complete, unambiguous directory.
private struct ReleaseBetaGroups {
  private struct Entry {
    let id: String
    let name: String
    let attributes: [String: Any]
    let record: [String: Any]

    var fields: [String] {
      let kind: String
      if let internalGroup = attributes["isInternalGroup"] as? Bool {
        kind = internalGroup ? "internal" : "external"
      } else {
        kind = "unknown"
      }
      func flag(_ key: String) -> String {
        guard let value = attributes[key] as? Bool else { return "unknown" }
        return value ? "yes" : "no"
      }
      return [
        name, kind, "all-builds=\(flag("hasAccessToAllBuilds"))",
        "public-link=\(flag("publicLinkEnabled"))", "id=\(id)",
      ]
    }
  }

  private let entries: [Entry]
  var records: [[String: Any]] { entries.map(\.record) }
  var lines: [String] { releaseTable(entries.map(\.fields), quoteNames: true) }

  init?(_ groups: [[String: Any]]) {
    var ids = Set<String>()
    var valid: [Entry] = []
    for group in groups {
      guard let id = group["id"] as? String, !id.isEmpty,
        id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }),
        ids.insert(id).inserted, let attributes = group["attributes"] as? [String: Any],
        let name = attributes["name"] as? String,
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { return nil }
      valid.append(Entry(id: id, name: name, attributes: attributes, record: group))
    }
    entries = valid
  }

  func matching(_ selector: String) -> [String: Any]? {
    guard !selector.isEmpty, selector == releaseDisplayField(selector),
      selector == selector.trimmingCharacters(in: .whitespacesAndNewlines)
    else { return nil }
    if selector.hasPrefix("id=") {
      // A literal name can predate the selector spelling. Never silently
      // switch an existing name-based command to another audience.
      guard !entries.contains(where: { $0.name == selector }) else { return nil }
      return entries.first(where: { "id=" + $0.id == selector })?.record
    }
    let matches = entries.filter { selector == $0.id || selector == $0.name }
    return matches.count == 1 ? matches.first?.record : nil
  }
}

private func releaseBetaGroups() -> ReleaseBetaGroups {
  let path =
    "/v1/apps/\(appID())/betaGroups"
    + "?fields[betaGroups]=name,isInternalGroup,hasAccessToAllBuilds,publicLinkEnabled"
    + "&limit=200"
  guard let directory = ReleaseBetaGroups(apiAllPages(path).data) else {
    releaseFail("incomplete or inconsistent TestFlight group list")
  }
  return directory
}

private func releaseFindBetaGroup(named groupName: String) -> [String: Any] {
  guard let group = releaseBetaGroups().matching(groupName) else {
    releaseFail("expected one beta group. Check names and identifiers with beta-groups.")
  }
  return group
}

private func betaGroupsCommand(_ arguments: [String]) {
  let asJSON: Bool
  switch arguments {
  case []: asJSON = false
  case ["--json"]: asJSON = true
  default: releaseFail("usage: beta-groups [--json]")
  }
  let groups = releaseBetaGroups()
  if asJSON {
    printJSON(["data": groups.records])
    return
  }
  for line in groups.lines { print(line) }
}

// Distributes the named candidate, or the newest build when no ID is given.
// External testers need beta review; internal testers need only a valid build.
// App Store build attachment is a separate command.
func distribute(_ platformName: String, _ groupName: String, _ candidateID: String? = nil) {
  let targetPlatform = apiPlatform(platformName)
  // Validate the target group before any mutation (including What to Test).
  let group = releaseFindBetaGroup(named: groupName)
  guard let groupID = group["id"] as? String else {
    releaseFail("beta group '\(groupName)' has no identifier")
  }
  let groupAttributes = group["attributes"] as? [String: Any] ?? [:]
  let buildsPath =
    "/v1/builds?filter[app]=\(appID())"
    + "&filter[preReleaseVersion.platform]=\(targetPlatform)&sort=-uploadedDate&limit=100"
  let candidates = dataArray(api("GET", buildsPath))
  let selected =
    candidateID.map { id in candidates.first { $0["id"] as? String == id } }
    ?? candidates.first
  guard let build = selected, let buildID = build["id"] as? String
  else { releaseFail("no \(platformName) build to distribute") }
  let attributes = build["attributes"] as? [String: Any] ?? [:]
  guard attributes["processingState"] as? String == "VALID",
    attributes["expired"] as? Bool != true
  else { releaseFail("candidate must finish processing and must not be expired") }
  pushWhatToTest(platformName, buildID)
  // An internal group with access to all builds takes every build that
  // finished processing; App Store Connect refuses adding one by hand.
  if groupAttributes["hasAccessToAllBuilds"] as? Bool == true {
    print("group '\(groupName)' gets every \(platformName) build automatically")
    return
  }
  api(
    "POST", "/v1/betaGroups/\(groupID)/relationships/builds",
    body: [
      "data": [["type": "builds", "id": buildID]]
    ])
  print("added \(platformName) build to group '\(groupName)'")
  if groupAttributes["isInternalGroup"] as? Bool == true {
    return
  }
  let review = api("GET", "/v1/builds/\(buildID)/betaAppReviewSubmission")["data"] as? [String: Any]
  guard review == nil else {
    print("beta review already exists for the \(platformName) build")
    return
  }
  let submission = apiResponse(
    "POST", "/v1/betaAppReviewSubmissions",
    body: [
      "data": [
        "type": "betaAppReviewSubmissions",
        "relationships": ["build": ["data": ["type": "builds", "id": buildID]]],
      ]
    ])
  if httpSuccessStatusRange.contains(submission.status) {
    print("submitted \(platformName) build for beta review")
  } else if apiErrorCodes(submission.body).contains(anotherBuildInReview) {
    // One build of a version is in beta review at a time; this one waits
    // in the group and is submitted again once that review ends.
    print(
      "another \(platformName) build of this version is in beta review; "
        + "run distribute again once it ends to submit this one")
  } else {
    releaseFail(
      "HTTP \(submission.status) on POST /v1/betaAppReviewSubmissions: \(submission.text)")
  }
}

private let buildProcessingPollIntervalSeconds: TimeInterval = 15
private let buildProcessingTimeoutSeconds: TimeInterval = 900
private let buildPollMaximumPages = 100

private func releaseWhatToTestValidationError(
  platformName: String,
  version: String?,
  metadata: [String: Any]
) -> String? {
  guard let notesVersion = metadata["whatToTestVersion"] as? String,
    let version,
    notesVersion == version
  else {
    return "What to Test in Metadata/appstore.json is for version "
      + "\(metadata["whatToTestVersion"] as? String ?? "none"), the build is "
      + "\(version ?? "unknown"): write the notes for this version and set "
      + "whatToTestVersion"
  }
  let locales = metadata["localizations"] as? [String: Any] ?? [:]
  guard !locales.isEmpty else {
    return "What to Test localizations are missing in Metadata/appstore.json"
  }
  let missing = locales.keys.sorted().filter { locale in
    let entry = locales[locale] as? [String: Any] ?? [:]
    let text = (entry["whatToTest"] as? [String: Any])?[platformName] as? String
    return text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
  }
  guard missing.isEmpty else {
    return "What to Test for \(platformName) is missing in "
      + "\(missing.joined(separator: ", ")) in Metadata/appstore.json"
  }
  return nil
}

private enum ReleaseBuildReadiness: Equatable {
  case pending
  case ready(String)
  case terminal(String)
}

private struct ReleaseWaitError: Error, Equatable {
  let message: String
}

private func releaseIsRetryablePollStatus(_ status: Int) -> Bool {
  status == 0 || status == httpTooManyRequestsStatus || httpServerErrorStatusRange.contains(status)
}

private func releaseEvaluateBuildReadiness(
  builds: [[String: Any]],
  included: [[String: Any]],
  version: String,
  buildNumber: String
) -> ReleaseBuildReadiness {
  var marketingByRecord: [String: String] = [:]
  for entry in included where entry["type"] as? String == "preReleaseVersions" {
    if let id = entry["id"] as? String,
      let marketing = (entry["attributes"] as? [String: Any])?["version"] as? String
    {
      marketingByRecord[id] = marketing
    }
  }
  var uniqueMatches: [String: [String: Any]] = [:]
  for entry in builds {
    let attributes = entry["attributes"] as? [String: Any] ?? [:]
    let entryBuild = attributes["version"] as? String ?? ""
    let relationship =
      ((entry["relationships"] as? [String: Any])?["preReleaseVersion"]
      as? [String: Any])?["data"] as? [String: Any]
    let recordID = relationship?["id"] as? String ?? ""
    guard marketingByRecord[recordID] == version, entryBuild == buildNumber else { continue }
    guard let id = entry["id"] as? String, !id.isEmpty else {
      return .terminal("matched build \(version) (\(buildNumber)) has no identifier")
    }
    uniqueMatches[id] = entry
  }
  guard uniqueMatches.count <= 1 else {
    return .terminal("multiple builds matched \(version) (\(buildNumber))")
  }
  guard let (buildID, build) = uniqueMatches.first else {
    return .pending
  }
  let attributes = build["attributes"] as? [String: Any] ?? [:]
  if attributes["expired"] as? Bool == true {
    return .terminal("build \(version) (\(buildNumber)) (\(buildID)) has expired")
  }
  switch attributes["processingState"] as? String ?? "" {
  case "VALID":
    return .ready(buildID)
  case "", "PROCESSING":
    return .pending
  case let state:
    return .terminal("build \(version) (\(buildNumber)) (\(buildID)) ended in state \(state)")
  }
}

private func releasePollBuildReadiness(
  initialPath: String,
  version: String,
  buildNumber: String,
  fetch: (String) -> ReleaseAPIResponse
) -> ReleaseBuildReadiness {
  var nextPath: String? = initialPath
  var seen = Set<String>()
  var allBuilds: [[String: Any]] = []
  var allIncluded: [[String: Any]] = []
  while let currentPath = nextPath {
    guard seen.count < buildPollMaximumPages, seen.insert(currentPath).inserted else {
      return .terminal("App Store Connect pagination repeated or exceeded its limit")
    }
    let response = fetch(currentPath)
    if !httpSuccessStatusRange.contains(response.status) {
      if releaseIsRetryablePollStatus(response.status) {
        print("transient poll error (HTTP \(response.status)); retrying...")
        fflush(stdout)
        return .pending
      }
      return .terminal("HTTP \(response.status) on GET \(currentPath): \(response.text)")
    }
    guard let pageData = response.body["data"] as? [[String: Any]] else {
      return .terminal("unexpected App Store Connect collection shape")
    }
    allBuilds.append(contentsOf: pageData)
    allIncluded.append(contentsOf: response.body["included"] as? [[String: Any]] ?? [])
    nextPath = releaseContinuation(response.body)
  }
  return releaseEvaluateBuildReadiness(
    builds: allBuilds, included: allIncluded, version: version, buildNumber: buildNumber)
}

private func releaseWaitForBuildReady(
  timeout: TimeInterval = buildProcessingTimeoutSeconds,
  pollInterval: TimeInterval = buildProcessingPollIntervalSeconds,
  now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
  wait: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
  poll: () -> ReleaseBuildReadiness
) -> Result<String, ReleaseWaitError> {
  let deadline = now() + timeout
  while true {
    switch poll() {
    case .ready(let buildID):
      return .success(buildID)
    case .terminal(let message):
      return .failure(ReleaseWaitError(message: message))
    case .pending:
      let remaining = deadline - now()
      if remaining <= 0 {
        return .failure(
          ReleaseWaitError(message: "timed out waiting for App Store Connect build processing"))
      }
      wait(min(pollInterval, remaining))
    }
  }
}

/// Spawn a detached background child in its own session with stdin bound to
/// `/dev/null` and stdout/stderr redirected to a private (`0600`) log file.
private func releaseSpawnDetached(
  executable: String,
  arguments: [String],
  workingDirectory: URL,
  logURL: URL,
  environment: [String: String] = ProcessInfo.processInfo.environment
) -> Result<pid_t, ReleaseWaitError> {
  let devNull = open("/dev/null", O_RDONLY | O_CLOEXEC)
  guard devNull >= 0 else {
    return .failure(ReleaseWaitError(message: "could not open /dev/null (errno \(errno))"))
  }
  defer { close(devNull) }

  let logFD = open(
    logURL.path, O_CREAT | O_TRUNC | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
  guard logFD >= 0 else {
    return .failure(
      ReleaseWaitError(message: "could not open \(logURL.path) (errno \(errno))"))
  }
  defer { close(logFD) }

  var fileActions: posix_spawn_file_actions_t?
  guard posix_spawn_file_actions_init(&fileActions) == 0 else {
    return .failure(ReleaseWaitError(message: "could not initialize spawn file actions"))
  }
  defer { posix_spawn_file_actions_destroy(&fileActions) }
  guard
    posix_spawn_file_actions_adddup2(&fileActions, devNull, STDIN_FILENO) == 0,
    posix_spawn_file_actions_adddup2(&fileActions, logFD, STDOUT_FILENO) == 0,
    posix_spawn_file_actions_adddup2(&fileActions, logFD, STDERR_FILENO) == 0,
    posix_spawn_file_actions_addchdir(&fileActions, workingDirectory.path) == 0
  else {
    return .failure(ReleaseWaitError(message: "could not configure spawn file actions"))
  }

  var attributes: posix_spawnattr_t?
  guard posix_spawnattr_init(&attributes) == 0 else {
    return .failure(ReleaseWaitError(message: "could not initialize spawn attributes"))
  }
  defer { posix_spawnattr_destroy(&attributes) }
  let flags = Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT)
  guard posix_spawnattr_setflags(&attributes, flags) == 0 else {
    return .failure(ReleaseWaitError(message: "could not set detached spawn flags"))
  }

  let argvValues = [executable] + arguments
  let envValues = environment.map { "\($0.key)=\($0.value)" }
  var argvPointers = argvValues.map { strdup($0) } + [nil]
  var envPointers = envValues.map { strdup($0) } + [nil]
  defer {
    for pointer in argvPointers { free(pointer) }
    for pointer in envPointers { free(pointer) }
  }

  var childPID: pid_t = 0
  let spawnStatus = posix_spawn(
    &childPID, executable, &fileActions, &attributes, &argvPointers, &envPointers)
  guard spawnStatus == 0 else {
    return .failure(
      ReleaseWaitError(message: "posix_spawn failed with status \(spawnStatus)"))
  }
  return .success(childPID)
}

private func releaseSpawnWhatToTestMonitor(
  platform: ReleaseCandidatePlatform,
  version: String,
  buildNumber: String
) {
  if let problem = releaseWhatToTestValidationError(
    platformName: platform.rawValue, version: version, metadata: metadata)
  {
    print("Skipping background What to Test monitor for \(platform.rawValue): \(problem)")
    return
  }
  let logURL = releaseTestFlightBuildRoot.appendingPathComponent(
    "what-to-test-\(platform.rawValue)-\(buildNumber).log")
  let invoked = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
  let executable: String
  let arguments: [String]
  if invoked.pathExtension == "swift" {
    executable = "/usr/bin/swift"
    arguments = [invoked.path, "what-to-test", platform.rawValue, version, buildNumber]
  } else {
    executable = invoked.path
    arguments = ["what-to-test", platform.rawValue, version, buildNumber]
  }
  switch releaseSpawnDetached(
    executable: executable, arguments: arguments, workingDirectory: releaseRepositoryRoot,
    logURL: logURL)
  {
  case .success(let pid):
    print(
      "Monitoring \(platform.rawValue) \(version) (\(buildNumber)) in background "
        + "(pid \(pid)) to attach What to Test; log: \(logURL.path)")
  case .failure(let error):
    print(
      "Warning: could not start background What to Test monitor (\(error.message)); "
        + "run `what-to-test \(platform.rawValue) \(version) \(buildNumber)` once processing completes."
    )
  }
}

private func whatToTestCommand(_ platformName: String, _ version: String, _ buildNumber: String) {
  let targetPlatform = apiPlatform(platformName)
  guard let validBuild = ReleaseBundleNumber(buildNumber, as: .build) else {
    releaseFail("invalid build number. See the release runbook for accepted versions.")
  }
  if let problem = releaseWhatToTestValidationError(
    platformName: platformName, version: version, metadata: metadata)
  {
    releaseFail(problem)
  }
  print("Monitoring \(platformName) \(version) (\(validBuild.text)) until VALID...")
  fflush(stdout)
  let path =
    "/v1/builds?filter[app]=\(appID())"
    + "&filter[preReleaseVersion.platform]=\(targetPlatform)"
    + "&filter[version]=\(validBuild.text)"
    + "&include=preReleaseVersion"
    + "&fields[builds]=version,processingState,expired,preReleaseVersion"
    + "&fields[preReleaseVersions]=version"
    + "&limit=200"
  let outcome = releaseWaitForBuildReady {
    releasePollBuildReadiness(
      initialPath: path, version: version, buildNumber: validBuild.text,
      fetch: { apiResponse("GET", $0) })
  }
  switch outcome {
  case .success(let buildID):
    pushWhatToTest(platformName, buildID)
    print(
      "attached What to Test to \(platformName) \(version) (\(validBuild.text)) (id=\(buildID))")
    fflush(stdout)
  case .failure(let error):
    releaseFail("\(platformName) \(version) (\(validBuild.text)): \(error.message)")
  }
}

// Sets the build's TestFlight "What to Test" in every locale of
// Metadata/appstore.json: the text testers see with the build. The notes
// are mandatory and written for one version, named by whatToTestVersion,
// so a build of another version, or a locale without the platform's
// text, stops the distribution before the build reaches any group. A
// locale already present on the build is updated.
func pushWhatToTest(_ platformName: String, _ buildID: String) {
  let buildVersion =
    (api("GET", "/v1/builds/\(buildID)/preReleaseVersion")["data"] as? [String: Any])
    .flatMap { ($0["attributes"] as? [String: Any])?["version"] as? String }
  if let problem = releaseWhatToTestValidationError(
    platformName: platformName, version: buildVersion, metadata: metadata)
  {
    releaseFail(problem)
  }
  let existing = existingLocalizations("/v1/builds/\(buildID)/betaBuildLocalizations?limit=50")
  for locale in localizations.keys.sorted() {
    let entry = localizations[locale] as? [String: Any] ?? [:]
    guard let text = (entry["whatToTest"] as? [String: Any])?[platformName] as? String
    else { continue }
    if let id = existing[locale] {
      api(
        "PATCH", "/v1/betaBuildLocalizations/\(id)",
        body: [
          "data": [
            "type": "betaBuildLocalizations", "id": id, "attributes": ["whatsNew": text],
          ]
        ])
    } else {
      api(
        "POST", "/v1/betaBuildLocalizations",
        body: [
          "data": [
            "type": "betaBuildLocalizations",
            "attributes": ["locale": locale, "whatsNew": text],
            "relationships": ["build": ["data": ["type": "builds", "id": buildID]]],
          ]
        ])
    }
    print("  what to test (\(locale)): set")
  }
}

// The error App Store Connect answers a beta review submission with while
// another build of the same version is in review.
let anotherBuildInReview = "ENTITY_UNPROCESSABLE.ANOTHER_BUILD_IN_REVIEW"

// Creates a beta tester in a beta group. Joining an external group is
// what makes App Store Connect send the TestFlight invitation email, so
// this is the whole "invite a new tester" flow; `invite` merely resends.
func addTester(_ email: String, _ groupName: String) {
  let group = releaseFindBetaGroup(named: groupName)
  guard let groupID = group["id"] as? String else {
    releaseFail("beta group '\(groupName)' has no identifier")
  }
  api(
    "POST", "/v1/betaTesters",
    body: [
      "data": [
        "type": "betaTesters",
        "attributes": ["email": email],
        "relationships": [
          "betaGroups": ["data": [["type": "betaGroups", "id": groupID]]]
        ],
      ]
    ])
  print("added \(email) to group '\(groupName)'")
}

// Removes a beta tester from a beta group.
func removeTester(_ email: String, _ groupName: String) {
  let group = releaseFindBetaGroup(named: groupName)
  guard let groupID = group["id"] as? String else {
    releaseFail("beta group '\(groupName)' has no identifier")
  }
  let testers = dataArray(api("GET", "/v1/betaTesters?filter[email]=\(email)"))
  guard let testerID = testers.first?["id"] as? String else {
    releaseFail("no beta tester with email \(email)")
  }
  api(
    "DELETE", "/v1/betaGroups/\(groupID)/relationships/betaTesters",
    body: [
      "data": [["type": "betaTesters", "id": testerID]]
    ])
  print("removed \(email) from group '\(groupName)'")
}

// Sends a TestFlight invitation email to an existing beta tester. The
// tester must already be on the app (in a group or assigned a build);
// this is the "resend invite" the App Store Connect UI offers.
func invite(_ email: String) {
  let testers = dataArray(api("GET", "/v1/betaTesters?filter[email]=\(email)"))
  guard let testerID = testers.first?["id"] as? String else {
    releaseFail("no beta tester with email \(email); add them to a group first")
  }
  api(
    "POST", "/v1/betaTesterInvitations",
    body: [
      "data": [
        "type": "betaTesterInvitations",
        "relationships": [
          "app": ["data": ["type": "apps", "id": appID()]],
          "betaTester": ["data": ["type": "betaTesters", "id": testerID]],
        ],
      ]
    ])
  print("TestFlight invite sent to \(email)")
}

func state() {
  let path =
    "/v1/apps/\(appID())/appStoreVersions?fields[appStoreVersions]="
    + "versionString,platform,appStoreState,build&include=build"
    + "&fields[builds]=version"
  let response = apiAllPages(path)
  var buildVersions: [String: String] = [:]
  for entry in response.included
  where entry["type"] as? String == "builds" {
    if let id = entry["id"] as? String, let attributes = entry["attributes"] as? [String: Any],
      let version = attributes["version"] as? String
    {
      buildVersions[id] = version
    }
  }
  var rows: [[String]] = []
  for version in response.data {
    let attributes = version["attributes"] as? [String: Any] ?? [:]
    let relationship = (version["relationships"] as? [String: Any])?["build"] as? [String: Any]
    let buildID = (relationship?["data"] as? [String: Any])?["id"] as? String
    let build = buildID.flatMap { buildVersions[$0] } ?? "-"
    rows.append([
      attributes["platform"] as? String ?? "-", attributes["versionString"] as? String ?? "-",
      attributes["appStoreState"] as? String ?? "-", "build=\(build)",
    ])
  }
  printReleaseTable(rows)
}

/// Bind complete positional arguments in the dispatch pattern.
///
/// Options with their own grammar are handled by the corresponding command.
private enum ReleaseOperands {
  case empty
  case excess
  case one(String)
  case pair(String, String)
  case triple(String, String, String)

  init(_ values: [String]) {
    var words = values.makeIterator()
    guard let first = words.next() else {
      self = .empty
      return
    }
    guard let second = words.next() else {
      self = .one(first)
      return
    }
    guard let third = words.next() else {
      self = .pair(first, second)
      return
    }
    self = words.next() == nil ? .triple(first, second, third) : .excess
  }
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first, !["help", "--help", "-h"].contains(command) else {
  printReleaseManagerUsage()
  exit(0)
}
let rest = Array(arguments.dropFirst())

guard !rest.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
  releaseFail("empty command argument")
}
private let localOperation = InstallLease.reserve(for: command)
defer { withExtendedLifetime(localOperation) { _ = $0 } }
switch (command, ReleaseOperands(rest)) {
case ("install-devices", _):
  installDevices(rest)
case ("install-macos", _):
  installMacOS(rest)
case ("purge-stale-registrations", _):
  installPurgeStaleRegistrationsCommand(rest)
case ("install-ios", _):
  installIOSCommand(rest)
case ("install-nfc-timing", _):
  installNFCTiming(rest)
case ("install-pkcs11", _):
  installPKCS11(rest)
case ("stamp", _):
  releaseStamp(rest)
case ("candidate", _):
  releaseCandidate(rest)
case ("preflight", _):
  releasePreflightCommand(rest)
case ("inspect-archive", .one(let path)):
  inspectReleaseArchive(URL(fileURLWithPath: path))
case ("capture-screenshots", _):
  releaseCaptureScreenshots(rest)
case ("get", .one(let path)):
  printJSON(api("GET", path))
case ("api", .pair(let method, let path)):
  printJSON(api(method.uppercased(), path))
case ("api", .triple(let method, let path, let input)):
  printJSON(api(method.uppercased(), path, body: readBody(input)))
case ("app-id", .empty): print(appID())
case ("state", .empty): state()
case ("beta-groups", _): betaGroupsCommand(rest)
case ("builds", .one(let platform)): builds(platform)
case ("version", .pair(let platform, let version)):
  versionReport(platform, ReleaseBundleNumber.requireMarketing(version))
case ("what-to-test", .triple(let platform, let version, let build)):
  whatToTestCommand(platform, ReleaseBundleNumber.requireMarketing(version), build)
case ("distribute", .one(let platform)): distribute(platform, "Beta")
case ("distribute", .pair(let platform, let group)): distribute(platform, group)
case ("distribute", .triple(let platform, let group, let build)): distribute(platform, group, build)
case ("add-tester", .one(let email)): addTester(email, "Beta")
case ("add-tester", .pair(let email, let group)): addTester(email, group)
case ("remove-tester", .one(let email)): removeTester(email, "Beta")
case ("remove-tester", .pair(let email, let group)): removeTester(email, group)
case ("invite", .one(let email)): invite(email)
case ("ensure-version", .pair(let platform, let version)):
  print(ensureVersion(platform, ReleaseBundleNumber.requireMarketing(version)))
case ("attach-build", .triple(let platform, let version, let build)):
  attachBuild(platform, ReleaseBundleNumber.requireMarketing(version), build)
case ("metadata", .pair(let platform, let version)):
  pushMetadata(platform, ReleaseBundleNumber.requireMarketing(version))
case ("app-info", .empty): pushAppInfo()
case ("review-contact", .pair(let platform, let version)):
  reviewContact(platform, ReleaseBundleNumber.requireMarketing(version))
case ("screenshots", .pair(let platform, let version)):
  pushScreenshots(platform, ReleaseBundleNumber.requireMarketing(version))
case ("asset-library", .empty): assetLibrary()
case ("prune-assets", .empty): pruneAssets(false)
case ("prune-assets", .one("--dry-run")): pruneAssets(true)
case ("beta-info", .empty): pushBetaInfo()
case ("age-rating", .empty): pushAgeRating()
case ("export-compliance", .one(let platform)): pushExportCompliance(platform)
case ("pricing", .empty): pushPricing()
case ("submissions", .empty): submissions()
case ("submit", .pair(let platform, let version)):
  submit(platform, ReleaseBundleNumber.requireMarketing(version))
default: releaseFail("unknown command or wrong arguments: '\(command)'; see the header")
}

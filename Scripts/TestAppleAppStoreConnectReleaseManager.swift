#!/usr/bin/env swift
// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

// Usage: swift Scripts/TestAppleAppStoreConnectReleaseManager.swift
//
// Checks the App Store Connect release manager's command line, environment
// loading, credential precedence, private-key validation, and URL host checks
// without reading real credentials or touching the network. The script is
// compiled once into a temporary directory and every case runs against its own
// isolated HOME directory.
//
// The shebang keeps its own line and a blank line follows it: swift-format
// joins a comment placed directly under the shebang onto the shebang line.

import Foundation

private let repositoryRoot = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()

private let managerPath = "Scripts/apple-app-store-connect-release-manager.swift"
private let successExitStatus: Int32 = 0
private let rejectedExitStatus: Int32 = 1
private let singleCaseCount = 1
private let interruptedExitStatus: Int32 = 130
private let commandTimeout: TimeInterval = 120
private let processGroupLauncher = """
  import os
  import sys
  executable_argument = 1
  if os.getpgrp() != os.getpid():
      os.setsid()
  os.execvp(sys.argv[executable_argument], sys.argv[executable_argument:])
  """
private let managerEntryPoint = "\nlet arguments = Array(CommandLine.arguments.dropFirst())\n"
private let readyMarker = Data("synthetic-signal-ready\n".utf8)
private let fixtureConfig =
  "MARKETING_VERSION = synthetic-original\r\nCURRENT_PROJECT_VERSION = synthetic-build\r\n"
private let fixtureModule =
  "internal enum ModuleVersion {\r\n  internal static let text = \"synthetic-original\"\r\n}\r\n"

private struct CommandResult {
  let status: Int32
  let output: String
}

private struct CommandCase {
  let name: String
  let arguments: [String]
  let envFile: String?
  let extraEnvironment: [String: String]
  let files: [String: String]
  let expectedStatus: Int32
  let expectedOutput: (URL) -> String
}

private func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("ERROR: \(message)\n".utf8))
  exit(1)
}

private func run(
  _ executable: String,
  _ arguments: [String],
  directory: URL,
  environment: [String: String]? = nil,
  signalAfterReady: Int32? = nil
) -> CommandResult {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = ["python3", "-c", processGroupLauncher, executable] + arguments
  process.currentDirectoryURL = directory
  process.standardInput = FileHandle.nullDevice
  if let environment {
    process.environment = environment
  }

  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = pipe

  do {
    try process.run()
  } catch {
    fail("could not start \(executable): \(error.localizedDescription)")
  }

  let timeout = DispatchWorkItem {
    if process.isRunning { kill(-process.processIdentifier, SIGKILL) }
  }
  DispatchQueue.global().asyncAfter(deadline: .now() + commandTimeout, execute: timeout)
  defer { timeout.cancel() }
  var data = Data()
  if let signalAfterReady {
    while !data.contains(readyMarker) {
      let bytes = pipe.fileHandleForReading.availableData
      guard !bytes.isEmpty else { break }
      data.append(bytes)
    }
    if data.contains(readyMarker) { kill(-process.processIdentifier, signalAfterReady) }
  }
  data.append(pipe.fileHandleForReading.readDataToEndOfFile())
  process.waitUntilExit()

  return CommandResult(
    status: process.terminationStatus,
    output: String(bytes: data, encoding: .utf8) ?? ""
  )
}

private func compileManager(into directory: URL) -> URL {
  let manager = repositoryRoot.appendingPathComponent(managerPath)
  let binary = directory.appendingPathComponent("apple-app-store-connect-release-manager")
  let result = run(
    "/usr/bin/xcrun",
    ["swiftc", manager.path, "-o", binary.path],
    directory: directory
  )
  if result.status != 0 {
    fail("could not compile \(managerPath):\n\(result.output)")
  }
  return binary
}

private func isolatedEnvironment(home: URL, overrides: [String: String]) -> [String: String] {
  var environment = ProcessInfo.processInfo.environment
  environment.removeValue(forKey: "ASC_KEY_ID")
  environment.removeValue(forKey: "ASC_ISSUER_ID")
  environment.removeValue(forKey: "ASC_PRIVATE_KEY_PATH")
  environment["HOME"] = home.path
  for (key, value) in overrides {
    environment[key] = value
  }
  return environment
}

private func rejected(_ name: String, _ arguments: [String], _ reason: String) -> CommandCase {
  CommandCase(
    name: name, arguments: arguments, envFile: nil, extraEnvironment: [:], files: [:],
    expectedStatus: rejectedExitStatus, expectedOutput: { _ in "FAIL: \(reason)" })
}

private func commandCases() -> [CommandCase] {
  [
    CommandCase(
      name: "help runs without credentials",
      arguments: ["--help"],
      envFile: nil,
      extraEnvironment: [:],
      files: [:],
      expectedStatus: successExitStatus,
      expectedOutput: { _ in
        "Usage: Scripts/apple-app-store-connect-release-manager.swift <command> [arguments]"
      }
    ),
    CommandCase(
      name: "stamp dry-run runs without credentials",
      arguments: ["stamp", "--dry-run"],
      envFile: nil,
      extraEnvironment: [:],
      files: [:],
      expectedStatus: successExitStatus,
      expectedOutput: { _ in "would stamp " }
    ),
    rejected(
      "unknown command fails cleanly without credentials", ["--not-a-command"],
      "unknown command or wrong arguments: '--not-a-command'"),
    rejected(
      "duplicate candidate build", ["candidate", "--build-number", "1", "--build-number", "2"],
      "duplicate --build-number"),
    rejected(
      "duplicate preflight build", ["preflight", "--build-number", "1", "--build-number", "2"],
      "duplicate --build-number"),
    rejected("duplicate upload flag", ["candidate", "--upload", "--upload"], "duplicate --upload"),
    rejected("preflight cannot upload", ["preflight", "--upload"], "unknown preflight argument"),
    rejected(
      "missing value before flag", ["candidate", "--build-number", "--upload"],
      "missing value for --build-number"),
    rejected(
      "preflight refuses bad versions first", ["preflight", "--build-number", "1..2"],
      "invalid build number"),
    rejected(
      "candidate refuses bad versions first", ["candidate", "--build-number", "1.2.3.4"],
      "invalid build number"),
    rejected(
      "duplicate capture platform",
      ["capture-screenshots", "--platform", "ios", "--platform", "unavailable"],
      "duplicate --platform"),
    rejected(
      "duplicate capture locale", ["capture-screenshots", "--locale", "fi", "--locale", "invalid"],
      "duplicate --locale"),
    rejected("duplicate selection", ["preflight", "ios", "macos"], "preflight accepts one"),
    rejected("unrecognized tag channel", ["stamp", "--tag", "other"], "--tag needs a channel"),
    rejected("unexpected tag operand", ["stamp", "--tag", "other", "wrong"], "usage: stamp"),
    rejected("missing version", ["submit", "macos"], "unknown command or wrong arguments"),
    rejected("empty version", ["submit", "macos", " "], "empty command argument"),
    rejected(
      "too many operands", ["api", "GET", "/v1/apps", "{}", "extra"],
      "unknown command or wrong arguments"),
    rejected(
      "refuse stray prune option", ["prune-assets", "--unexpected"],
      "unknown command or wrong arguments"),
    rejected(
      "refuse incomplete attachment", ["attach-build", "macos", "26.2.1"],
      "unknown command or wrong arguments"),
    rejected(
      "check exact attachment arity", ["attach-build", "macos", "26.2.1", "1", "unexpected"],
      "unknown command or wrong arguments"),
    rejected(
      "reject invalid submit version locally", ["submit", "ios", "26.2"],
      "invalid marketing version"),
    rejected(
      "validate the version report locally", ["version", "ios", "26.2"],
      "invalid marketing version"),
    rejected(
      "reject invalid metadata version locally", ["metadata", "ios", "26.2"],
      "invalid marketing version"),
    rejected(
      "reject invalid ensure-version version locally", ["ensure-version", "ios", "26.2"],
      "invalid marketing version"),
    rejected(
      "reject invalid review-contact version locally", ["review-contact", "ios", "26.2"],
      "invalid marketing version"),
    rejected(
      "reject invalid screenshots version locally", ["screenshots", "ios", "26.2"],
      "invalid marketing version"),
    rejected(
      "reject invalid attach-build version locally", ["attach-build", "ios", "26.2", "opaque"],
      "invalid marketing version"),
    rejected(
      "reject invalid what-to-test version locally",
      ["what-to-test", "ios", "26.2", "1798727645"],
      "invalid marketing version"),
    rejected(
      "reject invalid what-to-test build locally",
      ["what-to-test", "ios", "26.12.31", "1..2"],
      "invalid build number"),
    rejected(
      "reject incomplete what-to-test arity locally",
      ["what-to-test", "ios", "26.12.31"],
      "unknown command or wrong arguments"),
    rejected(
      "reject unknown what-to-test platform locally",
      ["what-to-test", "tvos", "26.12.31", "1798727645"],
      "platform is ios or macos, not 'tvos'"),
    rejected(
      "reject mismatched what-to-test notes version locally",
      ["what-to-test", "ios", "99.1.1", "1798727645"],
      "What to Test in Metadata/appstore.json is for version"),
    rejected(
      "unknown candidate flag fails cleanly", ["candidate", "--not-a-flag"],
      "unknown candidate argument: --not-a-flag"),
    rejected(
      "contradictory candidate upload flags fail cleanly",
      ["candidate", "--upload", "--no-upload"], "cannot combine --upload and --no-upload"),
    rejected(
      "preflight missing build number fails cleanly", ["preflight", "--build-number"],
      "missing value for --build-number"),
    rejected(
      "beta-groups rejects unknown flag cleanly", ["beta-groups", "--bad-flag"],
      "usage: beta-groups [--json]"),
    rejected(
      "beta-groups reports missing credentials cleanly", ["beta-groups"], "ASC_KEY_ID is not set"),
    rejected(
      "invalid JSON body fails before credentials", ["api", "POST", "/v1/apps", "not-json"],
      "the body is not a JSON object"),
    rejected(
      "relative API path is rejected before credentials", ["api", "GET", "v1/apps"],
      "bad path: v1/apps"),
    rejected(
      "foreign host URL is rejected before credentials", ["get", "https://example.com/v1/apps"],
      "bad path: https://example.com/v1/apps"),
    rejected("store command reports missing ASC_KEY_ID", ["app-id"], "ASC_KEY_ID is not set"),
    CommandCase(
      name: "env file loads export and quoted values",
      arguments: ["app-id"],
      envFile: """
        # App Store Connect credentials
        export ASC_KEY_ID="FILE_KEY"
        """,
      extraEnvironment: [:],
      files: [:],
      expectedStatus: rejectedExitStatus,
      expectedOutput: { _ in "FAIL: ASC_ISSUER_ID is not set" }
    ),
    CommandCase(
      name: "env file expands leading tilde in ASC_PRIVATE_KEY_PATH",
      arguments: ["app-id"],
      envFile: """
        ASC_KEY_ID="FILE_KEY"
        ASC_ISSUER_ID='FILE_ISSUER'
        ASC_PRIVATE_KEY_PATH="~/keys/custom.p8"
        """,
      extraEnvironment: [:],
      files: [:],
      expectedStatus: rejectedExitStatus,
      expectedOutput: { home in
        "FAIL: no key at \(home.appendingPathComponent("keys/custom.p8").path)"
      }
    ),
    CommandCase(
      name: "env file expands $HOME in ASC_PRIVATE_KEY_PATH",
      arguments: ["app-id"],
      envFile: """
        export ASC_KEY_ID=FILE_KEY
        export ASC_ISSUER_ID=FILE_ISSUER
        export ASC_PRIVATE_KEY_PATH='$HOME/keys/dollar.p8'
        """,
      extraEnvironment: [:],
      files: [:],
      expectedStatus: rejectedExitStatus,
      expectedOutput: { home in
        "FAIL: no key at \(home.appendingPathComponent("keys/dollar.p8").path)"
      }
    ),
    CommandCase(
      name: "caller environment overrides env file values",
      arguments: ["app-id"],
      envFile: """
        ASC_KEY_ID="FILE_KEY"
        ASC_ISSUER_ID="FILE_ISSUER"
        """,
      extraEnvironment: ["ASC_KEY_ID": "CALLER_KEY"],
      files: [:],
      expectedStatus: rejectedExitStatus,
      expectedOutput: { home in
        let expectedKey =
          home
          .appendingPathComponent(".appstoreconnect/private_keys/AuthKey_CALLER_KEY.p8")
          .path
        return "FAIL: no key at \(expectedKey)"
      }
    ),
    CommandCase(
      name: "malformed .p8 key fails before network call",
      arguments: ["app-id"],
      envFile: """
        ASC_KEY_ID="FILE_KEY"
        ASC_ISSUER_ID="FILE_ISSUER"
        ASC_PRIVATE_KEY_PATH="~/keys/bad.p8"
        """,
      extraEnvironment: [:],
      files: ["keys/bad.p8": "not-a-p256-key\n"],
      expectedStatus: rejectedExitStatus,
      expectedOutput: { home in
        let badKey = home.appendingPathComponent("keys/bad.p8").path
        return "FAIL: the .p8 at \(badKey) is not a readable P-256 key"
      }
    ),
  ]
}

/// The production helpers run unchanged under both Swift execution modes.
///
/// The isolated entry point supplies only synthetic commands and version files.
private let lifecycleDriver = #"""
  private let lifecycleRepeatCount = 65536
  private let lifecycleSingleOutputRepeatCount = 1
  private let lifecycleSemaphoreValue = 0
  private let lifecycleStdout = "synthetic-stdout\n"
  private let lifecycleStderr = "synthetic-stderr\n"
  private let lifecycleEmitter = """
  import sys
  _, repetitions, exit_status = sys.argv
  sys.stdout.write('synthetic-stdout\\n' * int(repetitions))
  sys.stderr.write('synthetic-stderr\\n' * int(repetitions))
  sys.exit(int(exit_status))
  """
  private let lifecycleMode = CommandLine.arguments.dropFirst().first ?? ""
  switch lifecycleMode {
  case "show-simulator":
    let target = "synthetic-device"
    let hub = ["-b", "com.apple.dt.Devices", "devices://device/open?id=" + target]
    let legacy = ["-a", "Simulator", "--args", "-CurrentDeviceUDID", target]
    var launched: [[String]] = []
    let modern = installShowSimulator(target) { launched.append($0); return true }
    guard modern, launched == [hub] else { releaseFail("unexpected Device Hub target") }
    launched.removeAll()
    let fallback = installShowSimulator(target) { launched.append($0); return $0 == legacy }
    guard fallback, launched == [hub, legacy] else { releaseFail("missing Simulator fallback") }
    guard !installShowSimulator(target, open: { _ in false }) else {
      releaseFail("missing simulator UI was reported as available")
    }
    print("synthetic-simulator-ok")
  case "temporary-build-paths":
    let temp = releaseFileManager.temporaryDirectory.resolvingSymlinksInPath()
    let expectedPrefix = temp.path + "/refineid-apple-cache-\(getuid())/"
    let installPath = installMacDerivedData.resolvingSymlinksInPath().path
    let storePath = storeScreenshots.resolvingSymlinksInPath().path
    let testflightPath = releaseTestFlightBuildRoot.resolvingSymlinksInPath().path
    guard installPath.hasPrefix(expectedPrefix),
      installPath.hasSuffix("/installs/install-macos"),
      storePath.hasPrefix(expectedPrefix),
      storePath.hasSuffix("/store-screenshots/output"),
      testflightPath.hasPrefix(expectedPrefix),
      testflightPath.hasSuffix("/testflight"),
      !installPath.hasPrefix(releaseRepositoryRoot.path + "/"),
      !storePath.hasPrefix(releaseRepositoryRoot.path + "/"),
      !testflightPath.hasPrefix(releaseRepositoryRoot.path + "/")
    else { releaseFail("unexpected temporary build path") }
    print("synthetic-temporary-paths-ok")
  case "what-to-test-monitor":
    let sampleMetadata: [String: Any] = [
      "whatToTestVersion": "26.12.31",
      "localizations": [
        "en-US": ["whatToTest": ["ios": "Test iOS", "macos": "Test Mac"]],
        "fi": ["whatToTest": ["ios": "Testaa iOS", "macos": ""]],
      ],
    ]
    guard
      releaseWhatToTestValidationError(
        platformName: "ios", version: "26.12.31", metadata: sampleMetadata) == nil,
      releaseWhatToTestValidationError(
        platformName: "ios", version: "26.12.30", metadata: sampleMetadata) != nil,
      releaseWhatToTestValidationError(
        platformName: "macos", version: "26.12.31", metadata: sampleMetadata) != nil,
      releaseWhatToTestValidationError(
        platformName: "ios", version: "26.12.31",
        metadata: ["whatToTestVersion": "26.12.31", "localizations": [:]]) != nil
    else { releaseFail("what-to-test validation mismatch") }
    let included: [[String: Any]] = [
      ["id": "prv-1", "type": "preReleaseVersions", "attributes": ["version": "26.12.31"]],
      ["id": "prv-other", "type": "preReleaseVersions", "attributes": ["version": "26.12.30"]],
    ]
    func buildEntry(
      _ id: String, state: String, buildVersion: String = "1798727645",
      marketingRef: String = "prv-1", expired: Bool = false
    ) -> [String: Any] {
      [
        "id": id,
        "attributes": ["version": buildVersion, "processingState": state, "expired": expired],
        "relationships": ["preReleaseVersion": ["data": ["id": marketingRef]]],
      ]
    }
    guard
      releaseEvaluateBuildReadiness(
        builds: [], included: included, version: "26.12.31", buildNumber: "1798727645") == .pending,
      releaseEvaluateBuildReadiness(
        builds: [
          buildEntry("b-old", state: "VALID", marketingRef: "prv-other"),
          buildEntry("b-other-num", state: "VALID", buildVersion: "1798727644"),
        ],
        included: included, version: "26.12.31", buildNumber: "1798727645") == .pending,
      releaseEvaluateBuildReadiness(
        builds: [buildEntry("b-1", state: "PROCESSING")], included: included,
        version: "26.12.31", buildNumber: "1798727645") == .pending,
      releaseEvaluateBuildReadiness(
        builds: [buildEntry("b-1", state: "VALID"), buildEntry("b-1", state: "VALID")],
        included: included, version: "26.12.31", buildNumber: "1798727645") == .ready("b-1")
    else { releaseFail("build readiness happy-path mismatch") }
    if case .terminal = releaseEvaluateBuildReadiness(
      builds: [buildEntry("b-1", state: "FAILED")], included: included,
      version: "26.12.31", buildNumber: "1798727645"),
      case .terminal = releaseEvaluateBuildReadiness(
        builds: [buildEntry("b-1", state: "INVALID")], included: included,
        version: "26.12.31", buildNumber: "1798727645"),
      case .terminal = releaseEvaluateBuildReadiness(
        builds: [buildEntry("b-1", state: "VALID", expired: true)], included: included,
        version: "26.12.31", buildNumber: "1798727645"),
      case .terminal = releaseEvaluateBuildReadiness(
        builds: [buildEntry("b-1", state: "VALID"), buildEntry("b-2", state: "VALID")],
        included: included, version: "26.12.31", buildNumber: "1798727645")
    {
      // All terminal states matched.
    } else {
      releaseFail("build readiness terminal-state mismatch")
    }
    guard
      releasePollBuildReadiness(
        initialPath: "/v1/builds", version: "26.12.31", buildNumber: "1798727645",
        fetch: { _ in ReleaseAPIResponse(status: 0, data: Data(), body: [:], text: "offline") })
        == .pending,
      releasePollBuildReadiness(
        initialPath: "/v1/builds", version: "26.12.31", buildNumber: "1798727645",
        fetch: { _ in ReleaseAPIResponse(status: 429, data: Data(), body: [:], text: "slow down") })
        == .pending,
      releasePollBuildReadiness(
        initialPath: "/v1/builds", version: "26.12.31", buildNumber: "1798727645",
        fetch: { _ in ReleaseAPIResponse(status: 503, data: Data(), body: [:], text: "unavailable") }
      ) == .pending
    else { releaseFail("retryable poll error mismatch") }
    if case .terminal = releasePollBuildReadiness(
      initialPath: "/v1/builds", version: "26.12.31", buildNumber: "1798727645",
      fetch: { _ in ReleaseAPIResponse(status: 403, data: Data(), body: [:], text: "forbidden") })
    {
      // Non-retryable 4xx failed fast.
    } else {
      releaseFail("non-retryable poll error should be terminal")
    }
    let detachedScratch = releaseFileManager.temporaryDirectory
      .appendingPathComponent("refineid-detached-test-\(UUID().uuidString)")
    try releaseFileManager.createDirectory(at: detachedScratch, withIntermediateDirectories: true)
    defer { try? releaseFileManager.removeItem(at: detachedScratch) }
    let detachedLog = detachedScratch.appendingPathComponent("monitor.log")
    let parentSid = getsid(0)
    let spawned = releaseSpawnDetached(
      executable: "/usr/bin/python3",
      arguments: [
        "-c",
        "import os; print(f'{os.getpid()} {os.getpgrp()} {os.getsid(0)}', flush=True)",
      ],
      workingDirectory: detachedScratch,
      logURL: detachedLog)
    guard case .success(let detachedPID) = spawned else {
      releaseFail("detached spawn failed")
    }
    var status: Int32 = 0
    _ = waitpid(detachedPID, &status, 0)
    let logText = (try? String(contentsOf: detachedLog, encoding: .utf8))?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    var logInfo = stat()
    guard stat(detachedLog.path, &logInfo) == 0,
      (logInfo.st_mode & 0o777) == (S_IRUSR | S_IWUSR),
      logText == "\(detachedPID) \(detachedPID) \(detachedPID)",
      detachedPID != parentSid
    else { releaseFail("detached session or log permissions mismatch: '\(logText)'") }
    var clock: TimeInterval = 0
    var sleeps: [TimeInterval] = []
    var pollSequence: [ReleaseBuildReadiness] = [.pending, .pending, .ready("b-ready")]
    let waited = releaseWaitForBuildReady(
      timeout: 30, pollInterval: 10,
      now: { clock },
      wait: { delta in
        sleeps.append(delta)
        clock += delta
      },
      poll: { pollSequence.removeFirst() })
    guard waited == .success("b-ready"), sleeps == [10, 10] else {
      releaseFail("build wait success mismatch")
    }
    clock = 0
    sleeps.removeAll()
    let timedOut = releaseWaitForBuildReady(
      timeout: 25, pollInterval: 10,
      now: { clock },
      wait: { delta in
        sleeps.append(delta)
        clock += delta
      },
      poll: { .pending })
    guard case .failure = timedOut, sleeps == [10, 10, 5] else {
      releaseFail("build wait timeout mismatch")
    }
    clock = 0
    sleeps.removeAll()
    let failed = releaseWaitForBuildReady(
      timeout: 25, pollInterval: 10,
      now: { clock },
      wait: { delta in
        sleeps.append(delta)
        clock += delta
      },
      poll: { .terminal("failed") })
    guard failed == .failure(ReleaseWaitError(message: "failed")), sleeps.isEmpty else {
      releaseFail("build wait terminal mismatch")
    }
    print("synthetic-what-to-test-monitor-ok")
  case "inherit":
    releaseRun("/usr/bin/env", ["python3", "-c", lifecycleEmitter,
      String(lifecycleSingleOutputRepeatCount), String(EXIT_SUCCESS)])
  case "capture":
    let result = releaseRun(
      "/usr/bin/env", ["python3", "-c", lifecycleEmitter, String(lifecycleRepeatCount), String(EXIT_SUCCESS)], capture: true)
    guard result.stdout == String(repeating: lifecycleStdout, count: lifecycleRepeatCount),
      result.stderr == String(repeating: lifecycleStderr, count: lifecycleRepeatCount)
    else { releaseFail("synthetic capture mismatch") }
    print("synthetic-capture-ok")
  case "failed-binary-scan":
    let result = releaseRun(
      "/usr/bin/env", ["python3", "-c", lifecycleEmitter, String(lifecycleSingleOutputRepeatCount), String(EXIT_FAILURE)],
      capture: true, allowFailure: true)
    _ = releaseBinaryInspectionOutput(result)
    releaseFail("accepted failed binary inspection")
  case "malformed-pages", "malformed-items":
    releaseReportSubmissions("first") { path in
      if path == "first" {
        let data: [[String: Any]] = [["id": "test", "attributes": ["state": "INCOMPLETE"]]]
        if lifecycleMode == "malformed-pages" {
          return ["data": data, "links": ["next": false]]
        }
        return ["data": data, "links": ["next": NSNull()]]
      }
      return ["data": [], "links": ["next": ["href": "invalid"]]]
    }
  case "incomplete-report":
    releaseReportSubmissions("first") { path in
      switch path {
      case "first":
        return ["data": [["id": "test", "attributes": ["state": "COMPLETE"]]],
          "links": ["next": "/last"]]
      case "/v1/reviewSubmissions/test/items":
        return ["data": [["id": "one"]], "links": ["next": "/more-items"]]
      case "/more-items":
        return ["data": [["id": "two"]]]
      case "/last":
        releaseFail("synthetic later failure")
      default:
        releaseFail("unexpected synthetic request")
      }
    }
  case "capture-failure":
    releaseRun("/usr/bin/env", ["python3", "-c", lifecycleEmitter,
      String(lifecycleSingleOutputRepeatCount), String(EXIT_FAILURE)], capture: true)
  case "stamp-success":
    releaseWithInstallStamp { version in
      guard releaseRead(releaseVersionConfig).contains(version.marketing),
        releaseRead(releaseVersionConfig).contains("CURRENT_PROJECT_VERSION = \(version.build)"),
        releaseRead(releaseModuleVersion).contains(version.moduleStamp)
      else { releaseFail("synthetic stamp did not apply") }
      print("synthetic-stamp-active")
    }
  case "stamp-failure":
    releaseWithInstallStamp { _ in releaseRun("/usr/bin/false", []) }
  case "stamp-interrupt":
    releaseWithInstallStamp { _ in
      FileHandle.standardOutput.write(Data("synthetic-signal-ready\n".utf8))
      DispatchSemaphore(value: lifecycleSemaphoreValue).wait()
    }
  case "archive-profiles":
    typealias AID = ReleaseApplicationIdentifier
    // ISO 7816-5 permits a RID alone through a RID plus the full extension.
    let provider = "A000000018"
    let longest = "A0000000181002030000000000000001"
    let invalid = [
      "", "A0000000", provider + "A", longest + "00", "+000000018",
      "A00000001G", "A00000001\u{FF18}", provider + "\n",
    ]
    guard let identifiers = AID.list([provider, longest]),
      identifiers.contains(where: { $0.hex == provider }),
      AID.list([provider.lowercased(), longest]) == identifiers,
      AID.list([]) == nil, AID.list([provider, provider.lowercased()]) == nil,
      invalid.allSatisfy({ AID($0) == nil && AID.list([provider, $0]) == nil })
    else { releaseFail("archive AID checks") }

    func universal(_ families: [Any], _ requirements: [String]) -> Bool {
      releaseSupportsUniversalApp([
        "UIDeviceFamily": families, "UIRequiredDeviceCapabilities": requirements,
      ])
    }
    // UIDeviceFamily table in the Info.plist Key Reference.
    let phone = 1
    let tablet = 2
    let universalFamily = [phone, tablet]
    let arm = ["arm64"]
    guard universal(universalFamily, arm), universal(universalFamily.reversed(), arm),
      !universal([phone], arm), !universal([tablet], arm), !universal([true, tablet], arm),
      !universal([phone, Double(tablet)], arm), !universal([phone, phone], arm),
      !universal([phone, tablet, tablet], arm), !universal([phone, Int.max], arm),
      !universal(universalFamily, []), !universal(universalFamily, arm + ["nfc"]),
      !releaseSupportsUniversalApp([:])
    else { releaseFail("universal archive requirements") }

    let products = releaseFileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let app = products.appendingPathComponent("Applications/RefineID.app")
    defer { try? releaseFileManager.removeItem(at: products) }
    try releaseFileManager.createDirectory(at: app, withIntermediateDirectories: true)
    guard releaseHasOnlyApp(app, in: products) else { releaseFail("missing expected app") }
    for extra in ["Other.app", "Extra/Deep/Other.app", "Applications/RefineID.app/Extra.APP"] {
      let foreign = products.appendingPathComponent(extra)
      try releaseFileManager.createDirectory(at: foreign, withIntermediateDirectories: true)
      guard !releaseHasOnlyApp(app, in: products) else { releaseFail("extra app was accepted") }
      try releaseFileManager.removeItem(at: foreign)
    }
    try releaseFileManager.removeItem(at: app)
    let alternate = products.appendingPathComponent("alternate")
    try releaseFileManager.createDirectory(at: alternate, withIntermediateDirectories: true)
    try releaseFileManager.createSymbolicLink(at: app, withDestinationURL: alternate)
    guard !releaseHasOnlyApp(app, in: products) else { releaseFail("linked app was accepted") }
    print("synthetic-archive-profiles-ok")
  case "release-numbers":
    typealias Number = ReleaseBundleNumber
    let invalid = [
      "", ".", "..", ".1", "1.", "1..2", "1.2.", "1.2.3.4", "1.2.x", "1.0.00", "01",
      "+1", "-1", " 1", "1 ", "1\n", "\u{FF11}", "1234567890123456789",
    ]
    guard invalid.allSatisfy({ Number($0, as: .build) == nil }),
      Number("123456789012345678", as: .build) != nil,
      Number("26.3", as: .marketing) == nil,
      Number("26.3.7", as: .marketing) != nil,
      let short = Number("1", as: .build),
      let middle = Number("1.0", as: .build),
      let full = Number("1.0.0", as: .build),
      let patch = Number("1.0.9", as: .build),
      let next = Number("1.0.10", as: .build),
      let minor = Number("1.2", as: .build),
      let major = Number("2", as: .build),
      short == middle, middle == full, full < patch, patch < next, next < minor, minor < major,
      short.matchesStamp("1"), !short.matchesStamp("1.0"), !full.matchesStamp("2.0.0"),
      !full.matchesStamp(nil)
    else { releaseFail("bundle number parsing or numeric ordering failed") }

    // UTC leap day 2024-02-29 at 05:07:09. The module uses HHMM, the app seconds.
    let date = Date(timeIntervalSince1970: 1_709_183_229)
    let stamp = releaseCalendarVersion(now: date)
    let justAfterMidnight = Date(timeIntervalSince1970: 1_709_165_229)
    guard stamp.marketing == "24.2.29", stamp.build == "1709183229",
      stamp.moduleStamp == "24.2.29.507",
      releaseCalendarVersion(now: justAfterMidnight).moduleStamp == "24.2.29.7"
    else { releaseFail("UTC build stamp changed") }
    let local = ReleaseCandidateRequest(.candidate, arguments: [])
    let upload = ReleaseCandidateRequest(
      .candidate, arguments: ["--build-number", "7.0", "--upload", "ios"])
    let check = ReleaseCandidateRequest(.preflight, arguments: ["macos", "--build-number", "7"])
    guard !local.upload, local.platforms == [.ios, .macos],
      upload.upload, upload.platforms == [.ios], upload.build.text == "7.0",
      !check.upload, check.platforms == [.macos], check.build == upload.build
    else { releaseFail("release request parsing failed") }
    print("synthetic-release-numbers-ok")
  case "complete-columns":
    let version = "123456789012345678"
    let state = "PENDING_DEVELOPER_RELEASE"
    let identifier = "id=synthetic"
    let header = "  " + version + " " + state + " " + identifier
    let lines = releaseTable([[version, state, identifier], ["1", "VALID", identifier]])
    guard releaseTable([]).isEmpty,
      lines.first == header, lines.last?.count == header.count,
      lines.last?.hasSuffix(identifier) == true,
      releaseTable([["Review\tGroup", "Line\nBreak"]]) == ["  Review\\tGroup Line\\nBreak"],
      releaseDisplayField("Review\tGroup") != releaseDisplayField("Review\\tGroup"),
      releaseDisplayField("Review\tGroup") != releaseDisplayField("Review Group")
    else { releaseFail("operator report lost content or changed row boundaries") }
    func group(_ id: String, _ name: String) -> [String: Any] {
      ["id": id, "attributes": ["name": name]]
    }
    let internalTeam = group("internal-team", "Review\tGroup")
    let externalTeam = group("external-team", "Review Group")
    let groups = [internalTeam, externalTeam]
    func id(_ selector: String, _ options: [[String: Any]]) -> String? {
      ReleaseBetaGroups(options)?.matching(selector)?["id"] as? String
    }
    let ambiguous = groups + [group("other-team", "Review Group")]
    let collision = groups + [group("other-team", "internal-team")]
    let reserved = groups + [group("other-team", "id=external-team")]
    let missingID: [String: Any] = ["attributes": ["name": "Review Group"]]
    let whitespace = groups + [group("other-team", "Review Group ")]
    guard let display = ReleaseBetaGroups(whitespace)?.lines,
      display.contains(where: { $0.contains("\"Review\\tGroup\"") && $0.contains("id=internal-team") }),
      display.contains(where: { $0.contains("\"Review Group\"") && $0.contains("id=external-team") }),
      display.contains(where: { $0.contains("\"Review Group \"") && $0.contains("id=other-team") }),
      id("id=external-team", reserved) == nil,
      id("external-team", reserved) == "external-team",
      id("Review Group", [missingID] + groups) == nil,
      ReleaseBetaGroups([["id": "test"]]) == nil,
      ReleaseBetaGroups(groups + [internalTeam]) == nil,
      id("Review Group", groups) == "external-team",
      id("Review\tGroup", groups) == nil,
      id("Review\\tGroup", groups) == nil,
      id("id=internal-team", groups) == "internal-team",
      id("Review Group", ambiguous) == nil,
      id("internal-team", collision) == nil,
      id("id=internal-team", collision) == "internal-team"
    else { releaseFail("group selection was ambiguous") }
    print("synthetic-complete-columns-ok")
  case "store-pixels":
    // App Store Connect display specifications, independent of the renderer.
    let tablet = StorePixelSize(width: 2048, height: 2732)
    guard StorePlatform.ipad.storeSize == tablet,
      StorePlatform.ios.storeSize == StorePixelSize(width: 1290, height: 2796),
      StorePlatform.macos.storeSize == StorePixelSize(width: 2880, height: 1800)
    else { releaseFail("store display selection") }

    // Use padded greyscale rows for content sampling and distinguishable
    // colour channels for the tablet. Coordinates are measured from the top.
    let faintEdge: UInt8 = 15
    func capture(_ size: StorePixelSize, marks: [CGRect]) -> StoreFrame {
      let colour = size == tablet
      guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
        let canvas = CGContext(
          data: nil, width: size.width, height: size.height, bitsPerComponent: UInt8.bitWidth,
          bytesPerRow: 0, space: colour ? rgb : CGColorSpaceCreateDeviceGray(),
          bitmapInfo: (colour ? CGImageAlphaInfo.noneSkipLast : .none).rawValue)
      else { releaseFail("synthetic capture canvas") }
      canvas.translateBy(x: 0, y: CGFloat(size.height))
      canvas.scaleBy(x: 1, y: -1)
      // Device RGB colours vary with the display profile. Specify sRGB
      // coordinates here as well as on the independent readback below.
      if colour {
        canvas.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
      } else {
        canvas.setFillColor(gray: 0, alpha: 1)
      }
      canvas.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
      for rect in marks {
        if colour {
          if rect.minY >= 54 {
            canvas.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
          } else if rect.minX > 1024 {
            canvas.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
          } else {
            canvas.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
          }
        } else {
          canvas.setFillColor(gray: 1, alpha: 1)
        }
        canvas.fill(rect)
      }
      if colour {
        // Less contrast than the strong stroke detector, but still visible.
        let edgeContrast = CGFloat(faintEdge) / CGFloat(UInt8.max)
        canvas.setFillColor(CGColor(srgbRed: edgeContrast, green: 0, blue: 0, alpha: 1))
        canvas.fill(CGRect(x: 52, y: 2, width: 1, height: 24))
      }
      let data = NSMutableData()
      guard let image = canvas.makeImage(),
        let output = CGImageDestinationCreateWithData(
          data, UTType.png.identifier as CFString, 1, nil)
      else { releaseFail("synthetic capture encoding") }
      CGImageDestinationAddImage(output, image, nil)
      guard CGImageDestinationFinalize(output), let frame = StoreFrame(data as Data)
      else { releaseFail("synthetic capture decoding") }
      return frame
    }
    let narrow = StorePixelSize(width: 37, height: 40)
    let wide = StorePixelSize(width: narrow.height, height: narrow.width)
    let content = CGRect(x: 6, y: 6, width: 14, height: 16)
    let top = CGRect(x: 0, y: 0, width: 35, height: 2)
    let blank = capture(narrow, marks: [])
    let statusOnly = capture(narrow, marks: [top])
    let pictured = capture(narrow, marks: [content])
    let rotated = capture(wide, marks: [content])
    guard !blank.showsContent, !statusOnly.showsContent, pictured.showsContent,
      StoreFrame(Data()) == nil, StoreFrame(Data(pictured.source.prefix(1))) == nil,
      blank != capture(wide, marks: []), pictured != rotated,
      pictured == capture(narrow, marks: [content]), pictured.removingTabletDate() == nil
    else { releaseFail("frame geometry, content or decode") }
    var history = StoreCaptureHistory()
    guard !history.record(pictured), !history.record(pictured), !history.record(nil),
      !history.record(pictured), !history.record(blank), !history.record(pictured),
      !history.record(rotated), !history.record(pictured), !history.record(pictured),
      history.record(capture(narrow, marks: [content]))
    else { releaseFail("consecutive visible frames") }

    let directory = releaseFileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try releaseFileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? releaseFileManager.removeItem(at: directory) }
    let file = directory.appendingPathComponent("prior.png")
    let prior = Data("previous capture".utf8)
    try prior.write(to: file)
    let ipad = StoreCaptureTarget.simulator(.ipad)
    let coarse = StoreCaptureTarget.desktop(windowWidth: Double(narrow.width))
    guard ipad.publish(pictured, to: file) != nil, coarse.publish(pictured, to: file) != nil,
      try Data(contentsOf: file) == prior else { releaseFail("rejected capture replaced a file") }
    let desktop = StoreCaptureTarget.desktop(windowWidth: 18)
    let link = directory.appendingPathComponent("link.png")
    try releaseFileManager.createSymbolicLink(at: link, withDestinationURL: file)
    guard desktop.publish(pictured, to: link) != nil, try Data(contentsOf: file) == prior,
      desktop.publish(pictured, to: file) == nil, try Data(contentsOf: file) == pictured.source
    else { releaseFail("desktop scale or publication") }
    guard storeMacDisplayScaleFailure(scale: nil) != nil,
      storeMacDisplayScaleFailure(scale: 0) != nil,
      storeMacDisplayScaleFailure(scale: -Double(storeMacMinimumScale)) != nil,
      storeMacDisplayScaleFailure(scale: .nan) != nil,
      storeMacDisplayScaleFailure(scale: .infinity) != nil,
      storeMacDisplayScaleFailure(scale: 1) != nil,
      storeMacDisplayScaleFailure(scale: Double(storeMacMinimumScale) - 0.5) != nil,
      storeMacDisplayScaleFailure(scale: Double(storeMacMinimumScale)) == nil,
      storeMacDisplayScaleFailure(scale: Double(storeMacMinimumScale) + 1) == nil
    else { releaseFail("desktop display preflight scale check") }

    // Sixteen empty columns belong inside the time. A wider break starts
    // the date. Right-side indicators and pixels below the bar must survive.
    let hour = CGRect(x: 8, y: 2, width: 12, height: 24)
    let minutes = CGRect(x: 36, y: 2, width: 16, height: 24)
    let date = CGRect(x: 80, y: 3, width: 240, height: 50)
    let indicators = CGRect(x: 1900, y: 4, width: 128, height: 30)
    let below = CGRect(x: 72, y: 54, width: 300, height: 120)
    let keep = [hour, minutes, indicators, below]
    // If the date is too close to the time, a gap before the app name
    // could be mistaken for the boundary and leave the full date behind.
    let closeDate = CGRect(x: 68, y: 3, width: 240, height: 50)
    let appName = CGRect(x: 340, y: 3, width: 128, height: 50)
    let ambiguous = capture(tablet, marks: keep + [closeDate, appName])
    guard ipad.publish(ambiguous, to: file) != nil, try Data(contentsOf: file) == pictured.source
    else { releaseFail("ambiguous time boundary replaced the prior capture") }
    let before = capture(tablet, marks: keep + [date])
    let expected = capture(tablet, marks: keep)
    guard ipad.publish(expected, to: file) != nil, try Data(contentsOf: file) == pictured.source,
      ipad.publish(before, to: file) == nil,
      let after = StoreFrame(try Data(contentsOf: file)), after == expected, before != expected
    else { releaseFail("date removal changed the wrong pixels") }
    // Read the encoded samples directly. Converting a calibrated NSColor
    // to sRGB would apply a second transform to values already in sRGB.
    guard let check = NSBitmapImageRep(data: after.source),
      check.colorSpace == .sRGB, check.bitsPerSample == UInt8.bitWidth
    else { releaseFail("colour readback") }
    func matches(_ x: Int, _ y: Int, red: UInt8, green: UInt8, blue: UInt8) -> Bool {
      var samples = [Int](repeating: 0, count: check.samplesPerPixel)
      check.getPixel(&samples, atX: x, y: y)
      return samples.starts(with: [Int(red), Int(green), Int(blue)])
    }
    guard matches(16, 10, red: .max, green: 0, blue: 0),
      matches(52, 10, red: faintEdge, green: 0, blue: 0),
      matches(90, 10, red: 0, green: 0, blue: 0),
      matches(1910, 10, red: 0, green: .max, blue: 0),
      matches(90, 54, red: 0, green: 0, blue: .max)
    else { releaseFail("independent sRGB comparison failed") }
    print("synthetic-store-pixels-ok")
  case "capture-cleanup":
    let profile = StoreSimulator(name: "synthetic", deviceType: "tablet")
    let identifier = UUID().uuidString
    let candidate: [String: Any] = [
      "isAvailable": true, "udid": identifier, "name": profile.name, "deviceTypeIdentifier": profile.deviceType,
      "state": "Booted",
    ]
    var different = candidate
    different["deviceTypeIdentifier"] = "phone"
    var unavailable = candidate
    unavailable["isAvailable"] = false
    var busy = candidate
    busy["state"] = "Shutting Down"
    guard StoreDeviceMatch(profile, in: [candidate]) == .available(identifier, wasBooted: true),
      StoreDeviceMatch(profile, in: []) == .missing,
      StoreDeviceMatch(profile, in: [different]) == .unsafe,
      StoreDeviceMatch(profile, in: [candidate, different]) == .unsafe,
      StoreDeviceMatch(profile, in: [unavailable]) == .unsafe,
      StoreDeviceMatch(profile, in: [unavailable, candidate]) == .unsafe,
      StoreDeviceMatch(profile, in: [busy]) == .unsafe
    else { releaseFail("unintended capture device") }
    let app = URL(fileURLWithPath: "synthetic.app")
    let locale = StoreLocale(folder: "fi", language: "fi", region: "fi_FI")
    for running in [false, true] {
      for phase in [
        "complete", "absent", "capture", "locale", "configuration", "launch", "query",
        "uninstall", "retained", "termination", "capture and termination", "recovery",
      ] {
        var events: [String] = []
        var installed = phase != "absent"
        let needsShutdown = phase.contains("termination") || phase == "recovery"
        let reject = phase.contains("capture") || phase == "recovery"
        let session = StoreSimulatorSession(
          identifier: "synthetic-device", platform: .ipad, wasBooted: running,
          command: { args in
            guard let operation = args.first else { return nil }
            events.append(operation)
            var reply = ""
            switch operation {
            case "listapps":
              reply = installed ? "{ \"fi.refineid.ReFineID\" = {}; }" : "{}"
              if phase == "query" { reply = "bad listing" }
            case "uninstall":
              guard phase != "uninstall" else { return nil }
              installed = phase == "retained"
            case "terminate" where needsShutdown:
              return ReleaseProcessResult(status: 1, stdout: "", stderr: "")
            case "shutdown" where phase == "recovery" && events.contains("terminate"):
              return nil
            case "status_bar" where phase == "locale", "ui" where phase == "configuration",
              "launch" where phase == "launch":
              return nil
            default: break
            }
            return ReleaseProcessResult(status: 0, stdout: reply, stderr: "")
          })
        let failure = session.capture([locale], app: app) { _, _, _ in
          reject ? "synthetic capture refusal" : nil
        }
        let launched = events.contains("launch")
        var cleanup: [String] = launched ? ["terminate"] : []
        if !running || needsShutdown { cleanup.append("shutdown") }
        if running { cleanup.append("bootstatus") }
        let success = ["complete", "absent", "termination"].contains(phase)
        guard (failure == nil) == success,
          Array(events.suffix(cleanup.count)) == cleanup,
          (!reject || failure?.contains("synthetic capture refusal") == true),
          (failure?.contains("Could not restore") == true) == (phase == "recovery"),
          (phase != "absent" || !events.contains("uninstall")),
          (!["query", "uninstall", "retained"].contains(phase) || !events.contains("install"))
        else { releaseFail("simulator cleanup failed after \(phase)") }
      }
    }
    print("synthetic-capture-cleanup-ok")
  case "install-exchange", "exchange-interrupt":
    let fm = releaseFileManager
    let scratch = releaseRepositoryRoot.appendingPathComponent("exchange-fixture")
    try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: scratch) }

    func product(at url: URL, name: String, identifier: String) throws {
      let contents = url.appendingPathComponent("Contents")
      let mac = contents.appendingPathComponent("MacOS")
      try fm.createDirectory(at: mac, withIntermediateDirectories: true)
      let binary = mac.appendingPathComponent(name)
      try Data("fixture".utf8).write(to: binary)
      try fm.setAttributes([.posixPermissions: S_IRWXU], ofItemAtPath: binary.path)
      let plist = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": identifier, "CFBundleExecutable": name],
        format: .xml, options: 0)
      try plist.write(to: contents.appendingPathComponent("Info.plist"))
    }
    let built = scratch.appendingPathComponent("built.app")
    let target = scratch.appendingPathComponent("RefineID.app")
    let unrelated = scratch.appendingPathComponent("other.app")
    let link = scratch.appendingPathComponent("link.app")
    let old = scratch.appendingPathComponent("prior.app")
    let competing = scratch.appendingPathComponent("refineid-deriveddata-backup/Build")
    try fm.createDirectory(at: competing, withIntermediateDirectories: true)
    try product(at: unrelated, name: "RefineID", identifier: "other")
    try product(at: built, name: "RefineID", identifier: "fi.refineid.ReFineID")
    try fm.createSymbolicLink(at: link, withDestinationURL: unrelated)
    var events: [String] = []
    func install(_ destination: URL, failure: String? = nil, canQuit: Bool = true) -> String? {
      installReplaceApp(
        from: built, at: destination, owner: InstallMacLocation(built),
        verify: { copy in
          events.append("verify")
          guard copy != built, copy != destination, installCompleteApp(copy) else {
            releaseFail("did not verify staged product")
          }
          return failure
        }, stop: { events.append("stop"); return canQuit })
    }
    guard install(target) != nil, events.isEmpty, !fm.fileExists(atPath: target.path)
    else { releaseFail("accepted missing extension products") }
    for (name, suffix) in [
      ("RefineIDTokenExtension", "token"), ("RefineIDRappTokenExtension", "rapp-token"),
      ("RefineIDSafariExtension", "safari-extension"),
    ] {
      try product(
        at: built.appendingPathComponent("Contents/PlugIns/\(name).appex"), name: name,
        identifier: "fi.refineid.ReFineID." + suffix)
    }
    guard install(link) != nil, install(unrelated) != nil,
      install(built) != nil, events.isEmpty,
      installIdentifier(of: unrelated) == "other",
      install(target) == nil, events == ["verify", "stop"], installCompleteApp(target)
    else { releaseFail("unsafe or failed initial installation") }
    let first = InstallMacLocation(target)
    let marker = target.appendingPathComponent("original")
    try Data("original".utf8).write(to: marker)
    if lifecycleMode == "exchange-interrupt" {
      releaseWithInstallStamp { _ in
        let result = installReplaceApp(
          from: built, at: target, owner: InstallMacLocation(built), verify: { _ in nil },
          stop: {
            FileHandle.standardOutput.write(Data("synthetic-signal-ready\n".utf8))
            let interrupted: Void? = macReady { _ in installCancellation.pending ? () : nil }
            return interrupted != nil
          })
        releaseFail(result ?? "unexpected publication on interrupt")
      }
    }

    events = []
    let plugin = target.appendingPathComponent(
      "Contents/PlugIns/RefineIDTokenExtension.appex/Contents/MacOS/RefineIDTokenExtension")
    let external = unrelated.appendingPathComponent("Contents/MacOS/RefineID")
    let saved = scratch.appendingPathComponent("saved")
    try fm.moveItem(at: plugin, to: saved)
    try fm.createSymbolicLink(at: plugin, withDestinationURL: external)
    guard InstallMacLocation(target) == .unsafe, install(target) != nil, events.isEmpty
    else { releaseFail("stop attempted on a redirected extension") }
    try fm.removeItem(at: plugin)
    try fm.moveItem(at: saved, to: plugin)
    guard install(target, failure: "rejected") == "rejected", events == ["verify"],
      install(target, canQuit: false) != nil, events == ["verify", "verify", "stop"],
      InstallMacLocation(target) == first, try Data(contentsOf: marker) == Data("original".utf8)
    else { releaseFail("lost working copy on preflight failure") }

    let moved = installReplaceApp(
      from: built, at: target, owner: InstallMacLocation(built), verify: { _ in nil },
      stop: {
        do {
          try fm.moveItem(at: target, to: old)
          try fm.copyItem(at: unrelated, to: target)
          return true
        } catch { releaseFail("could not stage concurrent replacement") }
      })
    guard moved != nil, installIdentifier(of: target) == "other", InstallMacLocation(old) == first
    else { releaseFail("overwrote a concurrent replacement") }
    try fm.removeItem(at: target)
    try fm.moveItem(at: old, to: target)
    guard install(target) == nil, InstallMacLocation(target) != first, installCompleteApp(target),
      !fm.fileExists(atPath: marker.path), fm.fileExists(atPath: competing.path),
      installCompleteApp(built), try fm.destinationOfSymbolicLink(atPath: link.path) == unrelated.path,
      try !fm.contentsOfDirectory(atPath: scratch.path).contains(where: { $0.hasPrefix(".refineid-install-") })
    else { releaseFail("failed exchange or unexpected cleanup") }
    for state in ["valid", "lost", "new", "foreign", "changed", "protected"] {
      var registered = false
      var attempts: [String] = []
      var reassigned = false
      let record = scratch.appendingPathComponent("alternate.app")
      if state == "foreign" { try fm.copyItem(at: unrelated, to: record) }
      if state == "changed" || state == "protected" { try fm.copyItem(at: built, to: record) }
      let registry = InstallRegistrations { _, arguments in
        var output = ""
        switch arguments.first {
        case "-dump":
          let appPath = state == "lost" && registered ? unrelated.path : target.path
          let identity = state == "lost" && registered ? "other" : "fi.refineid.ReFineID"
          output = "--------\npath: \(appPath)\nidentifier: \(identity)\n"
          if (state == "new" && registered) || ["foreign", "changed", "protected"].contains(state) {
            output += "--------\npath: \(record.path)\nidentifier: fi.refineid.ReFineID\n"
          }
        case "-m":
          if state == "changed" && !reassigned {
            reassigned = true
            do {
              try fm.moveItem(at: record, to: scratch.appendingPathComponent("reassigned.app"))
              try fm.copyItem(at: built, to: record)
            } catch { releaseFail("could not replace test registration") }
          }
        case "-f":
          registered = arguments.last == target.path
        default:
          attempts.append(arguments.first ?? "")
        }
        return ReleaseProcessResult(status: 0, stdout: output, stderr: "")
      }
      let response = registry.purge(
        keeping: target, dryRun: false, protected: state == "protected" ? record : nil)
      guard registered && attempts.isEmpty,
        (response == .complete(0)) == (state == "valid"),
        (state != "changed" || reassigned)
      else { releaseFail("unsafe or incomplete registration check") }
      if fm.fileExists(atPath: record.path) { try fm.removeItem(at: record) }
    }
    let owner = InstallMacLocation(built)
    let replaced = scratch.appendingPathComponent("first-build.app")
    let result = installReplaceApp(
      from: built, at: target, owner: InstallMacLocation(built), verify: { _ in nil },
      stop: {
        do {
          try fm.moveItem(at: built, to: replaced)
          try fm.copyItem(at: replaced, to: built)
          return true
        } catch { return false }
      })
    var retirementRequested = false
    guard installReplaceApp(
      from: built, at: target, owner: owner, verify: { _ in nil },
      stop: { retirementRequested = true; return true }) != nil, !retirementRequested
    else { releaseFail("staged the wrong build") }
    var retired: [URL] = []
    guard result == nil, InstallMacLocation(built) != owner,
      !installRetireProduct(built, owner: owner, unregister: { retired.append($0) }),
      retired.isEmpty, installCompleteApp(built),
      installRetireProduct(replaced, owner: owner, unregister: { retired.append($0) }),
      retired == [replaced], !fm.fileExists(atPath: replaced.path)
    else { releaseFail("retired another invocation's product") }
    let observed = InstallMacLocation(target)
    let raced = scratch.appendingPathComponent("raced.app")
    try fm.moveItem(at: target, to: raced)
    try fm.copyItem(at: unrelated, to: target)
    guard let unexpected = InstallEntry(target), let candidate = InstallEntry(built),
      InstallPublication.exchange(
        staged: built, candidate: candidate, target: target, previous: observed) == .restored,
      InstallEntry(target) == unexpected, InstallEntry(built) == candidate
    else { releaseFail("lost a racing destination") }
    let cancellation = InstallCancellation()
    cancellation.request()
    guard cancellation.publish({ .committed }) == .rejected else {
      releaseFail("committed despite cancellation")
    }
    do {
      guard let firstLease = InstallLease(directory: scratch) else { releaseFail("first lease") }
      guard withExtendedLifetime(firstLease, { InstallLease(directory: scratch) == nil }) else {
        releaseFail("overlapping install or capture")
      }
    }
    guard InstallLease(directory: scratch) != nil else { releaseFail("lease not released") }
    print("synthetic-install-exchange-ok")
  case "install-records":
    let scratch = releaseFileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let target = scratch.appendingPathComponent("RefineID.app")
    let stale = scratch.appendingPathComponent("other/RefineID.app")
    let driver = stale.appendingPathComponent("Contents/PlugIns/RefineIDTokenExtension.appex")
    var ordinal = 0
    func record(_ url: URL, id: String) -> String {
      ordinal += 1
      return "--------\npath:   \(url.path) (0x\(ordinal))\nidentifier:  \(id)\n"
    }
    let app = "fi.refineid.ReFineID"
    let dump = [
      record(target, id: app),
      record(target.appendingPathComponent("Contents/PlugIns/RefineIDTokenExtension.appex"), id: app + ".token"),
      record(stale, id: app), record(stale, id: app), record(driver, id: app + ".token"),
      record(scratch.appendingPathComponent("tests.app"), id: app + ".testhost"),
      record(scratch.appendingPathComponent("clone.app"), id: app + ".token"),
      record(scratch.appendingPathComponent("foreign.app"), id: app + ".something"),
      record(scratch.appendingPathComponent("test.xcarchive/Copy.app"), id: app),
      record(scratch.appendingPathComponent("CoreSimulator/Devices/Copy.app"), id: app),
      "--------\npath: /unmatched.app\n--------\nidentifier: \(app)\n",
    ].joined()
    let stalePaths = installServiceRecords(in: dump).filter { $0.competes(with: target) }.map(\.path)
    guard stalePaths.sorted() == [stale.path, driver.path].sorted()
    else { releaseFail("misidentified a stale registration") }
    print("synthetic-install-records-ok")
  case "install-exit":
    let installed = "/Applications/RefineID.app/Contents/MacOS/RefineID"
    let path = "/work tree/RefineID.app/Contents/MacOS/RefineID"
    let row = "    77   \(path)"
    guard let exact = MacProcess(row[...]), exact.identifier == 77, exact.executable == path,
      MacProcess(" 0 /not-a-process") == nil, MacProcess("-1 /invalid") == nil,
      MacProcess("82 /other/tool")?.executable != installed,
      MacProcess("83 /other/path/RefineID.app/Contents/MacOS/RefineID")?.executable != installed,
      MacProcess("84 /Applications/RefineID.app/Contents/MacOS/RefineID")?.executable == installed
    else { releaseFail("incorrect process identification") }
    // Request termination only from the Process instance this test created.
    let pipe = Pipe()
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/cat")
    child.standardInput = pipe
    child.standardOutput = FileHandle.nullDevice
    try child.run()
    defer {
      try? pipe.fileHandleForWriting.close()
      if child.isRunning { child.terminate() }
      child.waitUntilExit()
    }
    guard let process = MacProcess.list()?.first(where: { $0.identifier == child.processIdentifier }),
      process.executable == "/bin/cat"
    else { releaseFail("could not identify the test process") }
    let mismatch = "\(child.processIdentifier) /a/different/command"
    var requested = false
    guard let other = MacProcess(mismatch[...]),
      !other.stop(request: { requested = true; return true }), !requested, child.isRunning,
      !process.stop(request: { false }), child.isRunning,
      process.stop(request: { child.terminate(); return true })
    else { releaseFail("incorrect process stop request") }
    child.waitUntilExit()
    guard process.stop(request: { requested = true; return true }), !requested
    else { releaseFail("requested termination of an exited process") }
    print("synthetic-install-exit-ok")
  case "install-extensions":
    let target = URL(fileURLWithPath: "/Applications/RefineID.app")
    let paths = [
      "fi.refineid.ReFineID.token": "RefineIDTokenExtension.appex",
      "fi.refineid.ReFineID.rapp-token": "RefineIDRappTokenExtension.appex",
      "fi.refineid.ReFineID.safari-extension": "RefineIDSafariExtension.appex",
    ]
    for mode in ["success", "failed", "partial", "suffix", "other"] {
      var queried: [String] = []
      let missing = installPendingExtensions(in: target) { id in
        queried.append(id)
        guard let file = paths[id] else { return nil }
        if mode == "partial" && file.hasPrefix("RefineIDRapp") { return nil }
        var record = "enabled\t/Applications/RefineID.app/Contents/PlugIns/" + file
        if mode == "suffix" { record += ".old" }
        if mode == "other" { record = "extra\t/tmp" + record.dropFirst("enabled\t".count) }
        return ReleaseProcessResult(status: mode == "failed" ? 1 : 0, stdout: record + "\n", stderr: "")
      }
      let expected: [InstallMacExtension]
      switch mode {
      case "success": expected = []
      case "partial": expected = [.remote]
      default: expected = InstallMacExtension.allCases
      }
      guard queried.sorted() == paths.keys.sorted(), missing == expected
      else { releaseFail("unexpected extension readiness") }
    }
    print("synthetic-install-extensions-ok")
  case "probe-timeout":
    let probeBudget: TimeInterval = 0.1
    let late = macReady(by: .now() + probeBudget) { _ in
      Thread.sleep(forTimeInterval: probeBudget)
      return "late success"
    }
    guard late == nil else { releaseFail("accepted late query") }
    let inherited = Pipe()
    let readers = DispatchGroup()
    let pending = ReleasePipeBytes(inherited, readers: readers)
    guard readers.wait(timeout: .now()) == .timedOut else { releaseFail("unexpected EOF") }
    pending.cancel()
    guard readers.wait(timeout: .now() + .seconds(1)) == .success else {
      releaseFail("reader still running with an open writer")
    }
    try inherited.fileHandleForWriting.close()
    let start = DispatchTime.now()
    do {
      _ = try releaseExecute(
        "/bin/sleep", ["4"], currentDirectory: nil, capture: true, deadline: start + probeBudget)
      releaseFail("accepted stalled query")
    } catch ReleaseCommandError.timedOut {
      guard DispatchTime.now() < start + .seconds(2) else {
        releaseFail("probe held by process")
      }
    }
    print("synthetic-probe-timeout-ok")
  case "interrupt-capture":
    var didStop = false
    var didClean = false
    let result = storeWithMacLaunch(
      idle: { true },
      launch: { "owned" },
      capture: { _ in
        FileHandle.standardOutput.write(Data("synthetic-signal-ready\n".utf8))
        let received: Void? = macReady { _ in installCancellation.pending ? () : nil }
        guard received != nil else { releaseFail("capture signal was missed") }
        return nil
      },
      stop: { _ in didStop = true; return true },
      unregister: { didClean = true; return true })
    guard didStop && didClean && result == "capture interrupted" else {
      releaseFail("capture abandoned during interruption")
    }
    print("synthetic-interrupt-capture-ok")
  case "owned-capture":
    guard let child = StoreMacChild(executable: "/bin/sleep", arguments: ["30"]),
      child.process.isRunning, child.stop(), !child.process.isRunning
    else { releaseFail("could not stop owned process before AppKit registration") }
    for phase in ["occupied", "failed", "early exit", "competing", "successful", "stuck", "cleanup"] {
      var operations: [String] = []
      let owned = "capture"
      let failure = storeWithMacLaunch(
        idle: {
          let initial = operations.isEmpty
          operations.append("inspect")
          return initial ? phase != "occupied" : phase != "competing"
        },
        launch: { () -> String? in
          operations.append("launch")
          return phase == "failed" ? nil : owned
        },
        capture: { instance in
          operations.append("read " + instance)
          return ["early exit", "competing", "cleanup"].contains(phase) ? "closed" : nil
        },
        stop: { instance in
          operations.append("stop " + instance)
          return phase != "stuck"
        },
        unregister: { operations.append("unregister"); return phase != "cleanup" })
      if phase == "cleanup" {
        guard failure?.contains("closed") == true, failure?.contains("unregistration") == true
        else { releaseFail("lost cleanup failure") }
      }
      var expected = ["inspect"]
      if phase != "occupied" { expected.append("launch") }
      if !["occupied", "failed"].contains(phase) {
        expected += ["read capture", "stop capture"]
        if phase != "stuck" {
          expected.append("inspect")
          if phase != "competing" { expected.append("unregister") }
        }
      }
      guard operations == expected, (failure == nil) == (phase == "successful")
      else { releaseFail("incorrect capture ownership") }
    }
    print("synthetic-owned-capture-ok")
  case "registry-reconciliation":
    let base = releaseFileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let target = base.appendingPathComponent("RefineID.app")
    let stale = base.appendingPathComponent("other/RefineID.app")
    let token = "fi.refineid.ReFineID.token"
    let path = stale.appendingPathComponent("Contents/PlugIns/RefineIDTokenExtension.appex")
    for mode in ["success", "partial", "none", "concurrent", "unknown", "dry"] {
      var removedApp = false
      var removedExtension = false
      let registry = InstallRegistrations { _, arguments in
        var output = ""
        var status: Int32 = 0
        switch arguments.first {
        case "-dump":
          output = "--------\npath: \(target.path)\nidentifier: fi.refineid.ReFineID\n"
          if !removedApp || mode == "none" {
            output += "--------\npath: \(stale.path)\nidentifier: fi.refineid.ReFineID\n"
          }
        case "-m":
          if mode == "unknown" { return nil }
          if arguments.last == token, !removedExtension || ["partial", "none"].contains(mode) {
            output = "\(token)\t\(path.path)\n"
          }
        case "-u":
          guard arguments.last == stale.path else { releaseFail("unexpected application") }
          removedApp = true
          status = mode == "concurrent" ? 1 : 0
        case "-r":
          guard arguments.last == path.path else { releaseFail("unexpected extension") }
          removedExtension = true
          status = mode == "concurrent" ? 1 : 0
        default: releaseFail("unexpected registration action")
        }
        return ReleaseProcessResult(status: status, stdout: output, stderr: "")
      }
      let reply = registry.purge(keeping: target, dryRun: mode == "dry")
      let attempting = !["unknown", "dry"].contains(mode)
      guard removedApp == attempting && removedExtension == attempting else {
        releaseFail("unexpected removal attempt")
      }
      switch mode {
      case "success", "concurrent", "dry":
        guard reply == .complete(2) else { releaseFail("registration count") }
      case "unknown":
        guard case .failed = reply else { releaseFail("unknown registry state") }
      default:
        guard case .failed(let message) = reply,
          message.contains("RefineIDTokenExtension"), !message.contains(stale.path),
          message.contains("Launch Services") == (mode == "none")
        else { releaseFail("unreported incomplete registration cleanup") }
      }
    }
    print("synthetic-registry-reconciliation-ok")
  case "safari-configuration":
    let pointKey = "NSExtensionPointIdentifier"
    let handlerKey = "NSExtensionPrincipalClass"
    let storyboardKey = "NSExtensionMainStoryboard"
    let attributesKey = "NSExtensionAttributes"
    let configuration: [String: Any] = [
      pointKey: "com.apple.Safari.web-extension",
      handlerKey: "RefineIDSafariExtension.SafariWebExtensionHandler",
    ]
    var incorrectPoint = configuration
    incorrectPoint[pointKey] = "com.apple.ctk-tokens"
    var missingPoint = configuration
    missingPoint.removeValue(forKey: pointKey)
    var missingHandler = configuration
    missingHandler.removeValue(forKey: handlerKey)
    var incorrectHandler = configuration
    incorrectHandler[handlerKey] = "Unexpected.Handler"
    var conflictingStoryboard = configuration
    conflictingStoryboard[storyboardKey] = "Main"
    var optionalAttributes = configuration
    optionalAttributes[attributesKey] = [String: Any]()
    var malformedAttributes = configuration
    malformedAttributes[attributesKey] = "Unexpected"
    guard releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": configuration]),
      releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": optionalAttributes]),
      !releaseSafariExtensionConfigurationIsValid(in: [:]),
      !releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": "Unexpected"]),
      !releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": incorrectPoint]),
      !releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": missingPoint]),
      !releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": missingHandler]),
      !releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": incorrectHandler]),
      !releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": conflictingStoryboard]),
      !releaseSafariExtensionConfigurationIsValid(in: ["NSExtension": malformedAttributes])
    else { releaseFail("Safari archive configuration did not match expectations") }
    print("synthetic-safari-configuration-ok")
  case "appstore-copyright":
    let formatter = ISO8601DateFormatter()
    let owner = "Petri Koistinen"
    let year2027 = "2027"
    let year2028 = "2028"
    guard
      let startOf2027 = formatter.date(from: "\(year2027)-01-01T00:00:00Z"),
      let endOf2027 = formatter.date(from: "\(year2027)-12-31T23:59:59Z"),
      let startOf2028 = formatter.date(from: "\(year2028)-01-01T00:00:00Z"),
      appStoreVersionCopyright(owner: owner, now: startOf2027) == "\(year2027) \(owner)",
      appStoreVersionCopyright(owner: " \(owner) ", now: endOf2027) == "\(year2027) \(owner)",
      appStoreVersionCopyright(owner: owner, now: startOf2028) == "\(year2028) \(owner)"
    else { releaseFail("App Store copyright year formatting did not match expectations") }
    print("synthetic-appstore-copyright-ok")
  default:
    releaseFail("unknown synthetic mode")
  }
  """#

private func checkLifecycle(in directory: URL) -> (failures: Int, cases: Int) {
  let root = directory.appendingPathComponent("lifecycle", isDirectory: true)
  let scripts = root.appendingPathComponent("Scripts", isDirectory: true)
  let moduleDirectory = root.appendingPathComponent(
    "PKCS11Bridge/Sources/PKCS11Bridge", isDirectory: true)
  let source = scripts.appendingPathComponent("apple-app-store-connect-release-manager.swift")
  let binary = root.appendingPathComponent("manager")
  let config = root.appendingPathComponent("Version.xcconfig")
  let module = moduleDirectory.appendingPathComponent("ModuleVersion.swift")
  do {
    try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: moduleDirectory, withIntermediateDirectories: true)
    let metadataDirectory = root.appendingPathComponent("Metadata", isDirectory: true)
    try FileManager.default.createDirectory(
      at: metadataDirectory, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: metadataDirectory.appendingPathComponent("appstore.json"))
    let production = try String(
      contentsOf: repositoryRoot.appendingPathComponent(managerPath), encoding: .utf8)
    guard let entry = production.range(of: managerEntryPoint) else {
      fail("release manager entry point was not found")
    }
    try (String(production[..<entry.lowerBound]) + "\n" + lifecycleDriver).write(
      to: source, atomically: true, encoding: .utf8)
  } catch { fail("could not stage lifecycle fixtures") }
  let compiled = run("/usr/bin/xcrun", ["swiftc", source.path, "-o", binary.path], directory: root)
  guard compiled.status == successExitStatus else {
    fail("could not compile lifecycle fixture:\n\(compiled.output)")
  }
  let cases: [(String, Int32, String, Int32?)] = [
    ("show-simulator", successExitStatus, "synthetic-simulator-ok", nil),
    ("temporary-build-paths", successExitStatus, "synthetic-temporary-paths-ok", nil),
    ("what-to-test-monitor", successExitStatus, "synthetic-what-to-test-monitor-ok", nil),
    ("archive-profiles", successExitStatus, "synthetic-archive-profiles-ok", nil),
    ("release-numbers", successExitStatus, "synthetic-release-numbers-ok", nil),
    ("complete-columns", successExitStatus, "synthetic-complete-columns-ok", nil),
    ("store-pixels", successExitStatus, "synthetic-store-pixels-ok", nil),
    ("capture-cleanup", successExitStatus, "synthetic-capture-cleanup-ok", nil),
    ("install-exchange", successExitStatus, "synthetic-install-exchange-ok", nil),
    ("install-records", successExitStatus, "synthetic-install-records-ok", nil),
    ("install-exit", successExitStatus, "synthetic-install-exit-ok", nil),
    ("install-extensions", successExitStatus, "synthetic-install-extensions-ok", nil),
    ("probe-timeout", successExitStatus, "synthetic-probe-timeout-ok", nil),
    ("interrupt-capture", successExitStatus, "synthetic-interrupt-capture-ok", SIGINT),
    ("owned-capture", successExitStatus, "synthetic-owned-capture-ok", nil),
    ("registry-reconciliation", successExitStatus, "synthetic-registry-reconciliation-ok", nil),
    ("safari-configuration", successExitStatus, "synthetic-safari-configuration-ok", nil),
    ("appstore-copyright", successExitStatus, "synthetic-appstore-copyright-ok", nil),
    ("inherit", successExitStatus, "synthetic-stdout\n", nil),
    ("capture", successExitStatus, "synthetic-capture-ok", nil),
    ("failed-binary-scan", rejectedExitStatus, "FAIL: binary string inspection failed", nil),
    ("malformed-pages", rejectedExitStatus, "FAIL: malformed collection continuation", nil),
    ("malformed-items", rejectedExitStatus, "FAIL: malformed collection continuation", nil),
    ("incomplete-report", rejectedExitStatus, "FAIL: synthetic later failure", nil),
    ("capture-failure", rejectedExitStatus, "FAIL: command failed:", nil),
    ("stamp-success", successExitStatus, "synthetic-stamp-active", nil),
    ("stamp-failure", rejectedExitStatus, "FAIL: command failed: /usr/bin/false", nil),
    ("exchange-interrupt", interruptedExitStatus, "synthetic-signal-ready", SIGTERM),
    ("stamp-interrupt", interruptedExitStatus, "synthetic-signal-ready", SIGINT),
    ("stamp-interrupt", interruptedExitStatus, "synthetic-signal-ready", SIGTERM),
    ("stamp-interrupt", interruptedExitStatus, "synthetic-signal-ready", SIGHUP),
  ]
  var failures = 0
  let executionModes = [false, true]
  for interpreted in executionModes {
    for (mode, status, expected, interrupt) in cases {
      do {
        try Data(fixtureConfig.utf8).write(to: config)
        try Data(fixtureModule.utf8).write(to: module)
      } catch { fail("could not reset lifecycle fixtures") }
      let executable = interpreted ? "/usr/bin/swift" : binary.path
      let arguments = interpreted ? [source.path, mode] : [mode]
      let environment = isolatedEnvironment(home: root, overrides: [:])
      let result = run(
        executable, arguments, directory: root, environment: environment,
        signalAfterReady: interrupt)
      if mode == "exchange-interrupt" {
        let scratch = root.appendingPathComponent("exchange-fixture")
        let marker = scratch.appendingPathComponent("RefineID.app/original")
        let paths = try? FileManager.default.contentsOfDirectory(atPath: scratch.path)
        guard (try? Data(contentsOf: marker)) == Data("original".utf8),
          paths?.contains(where: { $0.hasPrefix(".refineid-install-") }) == false
        else { fail("interrupted install changed the target or leaked staging") }
        do { try FileManager.default.removeItem(at: scratch) } catch {
          fail("could not clean up interrupted fixture")
        }
      }
      let restored =
        (try? Data(contentsOf: config)) == Data(fixtureConfig.utf8)
        && (try? Data(contentsOf: module)) == Data(fixtureModule.utf8)
      let streams =
        !["inherit", "capture-failure"].contains(mode)
        || (result.output.contains("synthetic-stdout\n")
          && result.output.contains("synthetic-stderr\n"))
      let complete = !mode.hasPrefix("malformed-") || !result.output.contains("INCOMPLETE")
      let redacted =
        mode != "failed-binary-scan"
        || (!result.output.contains("synthetic-stdout")
          && !result.output.contains("synthetic-stderr"))
      let retained =
        mode != "incomplete-report"
        || result.output.contains("COMPLETE versions=2")
      guard result.status == status, result.output.contains(expected), restored, streams, complete,
        redacted,
        retained
      else {
        failures += 1
        FileHandle.standardError.write(
          Data(
            "FAIL: lifecycle \(mode), interpreter \(interpreted), exit \(result.status), restored \(restored):\n\(result.output)\n"
              .utf8))
        continue
      }
      print("ok: lifecycle \(mode), interpreter \(interpreted)")
    }
  }
  return (failures, cases.count * executionModes.count)
}

private func checkScriptEntry(in directory: URL) -> Bool {
  let result = run(
    repositoryRoot.appendingPathComponent(managerPath).path,
    ["--help"], directory: directory,
    environment: isolatedEnvironment(home: directory, overrides: [:]))
  guard result.status == successExitStatus,
    result.output.contains("Usage: Scripts/apple-app-store-connect-release-manager.swift")
  else {
    FileHandle.standardError.write(Data("FAIL: executable script entry\n".utf8))
    return false
  }
  print("ok: executable script entry")
  return true
}

private func main() {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("asc-release-manager-tests-\(UUID().uuidString)")
  do {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  } catch {
    fail("could not create \(directory.path): \(error.localizedDescription)")
  }
  defer { try? FileManager.default.removeItem(at: directory) }

  let binary = compileManager(into: directory)
  let cases = commandCases()
  let lifecycle = checkLifecycle(in: directory)
  let caseCount = cases.count + lifecycle.cases + singleCaseCount
  var failures = lifecycle.failures
  if !checkScriptEntry(in: directory) { failures += singleCaseCount }

  for (index, commandCase) in cases.enumerated() {
    let home = directory.appendingPathComponent("home-\(index)", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
      if let envFile = commandCase.envFile {
        let envDirectory = home.appendingPathComponent(".appstoreconnect", isDirectory: true)
        try FileManager.default.createDirectory(
          at: envDirectory, withIntermediateDirectories: true)
        try envFile.write(
          to: envDirectory.appendingPathComponent("env"),
          atomically: true,
          encoding: .utf8
        )
      }
      for (relativePath, contents) in commandCase.files {
        let fileURL = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
          at: fileURL.deletingLastPathComponent(),
          withIntermediateDirectories: true
        )
        try contents.write(to: fileURL, atomically: true, encoding: .utf8)
      }
    } catch {
      fail("could not stage \(commandCase.name): \(error.localizedDescription)")
    }

    let expected = commandCase.expectedOutput(home)
    let result = run(
      binary.path,
      commandCase.arguments,
      directory: repositoryRoot,
      environment: isolatedEnvironment(home: home, overrides: commandCase.extraEnvironment)
    )
    let matched = result.status == commandCase.expectedStatus && result.output.contains(expected)
    guard matched else {
      failures += 1
      FileHandle.standardError.write(
        Data(
          "FAIL: \(commandCase.name) \(commandCase.arguments): exit \(result.status), expected '\(expected)', output:\n\(result.output)\n"
            .utf8
        )
      )
      continue
    }
    print("ok: \(commandCase.name)")
  }

  if failures > 0 {
    fail("\(failures) of \(caseCount) release-manager cases failed")
  }

  print("ok: \(caseCount) release-manager cases")
}

main()

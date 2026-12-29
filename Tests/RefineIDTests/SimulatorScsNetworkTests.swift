// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@Suite
internal struct SimulatorScsNetworkTests {
  private static var root: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  /// Isolate the opt-in iPad test from normal launches, physical devices and the LAN.
  @Test
  internal func simulatorScsRequiresDebugIPadAndLoopback() throws {
    func source(_ name: String) throws -> String {
      try String(
        contentsOf: Self.root.appending(path: "Sources/App/\(name).swift"),
        encoding: .utf8)
    }
    let host = try source("SimulatorScsHost")
    let fixture = try source("SimulatorScsFixture")
    for file in [host, fixture] {
      #expect(file.contains("#if DEBUG && os(iOS) && targetEnvironment(simulator)"))
    }
    #expect(host.contains("UIDevice.current.userInterfaceIdiom == .pad"))
    #expect(host.contains("backend: session.backend"))
    #expect(fixture.contains("parameters.requiredLocalEndpoint = NWEndpoint.hostPort("))
    #expect(fixture.contains("host: .ipv4(.loopback), port: port"))
    #expect(host.contains("session = try? VirtualScsSession("))
    #expect(host.contains("PersistentTokenRegistry.shared.scsReader(origin: fixture.origin)"))
    #expect(host.contains("backend: reader.backend"))
    let entry = try source("RefineIDApp")
    #expect(entry.contains("if args.contains(\"--test-ipad-scs\") {"))
  }
}

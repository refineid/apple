// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

/// The outbound network contract, pinned.
///
/// New traffic-capable code, a changed Bluetooth declaration, or a
/// changed ATS shape fails here on purpose: update the contract in
/// `Documentation/design/network-contract.md` (and `Documentation/design/rapp.md`)
/// first, then this list.
@Suite
internal struct NetworkContractTests {
  private static var root: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  /// First-party Swift sources, relative to the repository root.
  private static func swiftFiles() -> [String] {
    let roots = ["Sources", "CardCore/Sources", "PKCS11Bridge/Sources"]
    var found: [String] = []
    for directory in roots {
      let url = root.appending(path: directory)
      guard
        let enumerator = FileManager.default.enumerator(
          at: url, includingPropertiesForKeys: [.isRegularFileKey]
        )
      else { continue }
      for item in enumerator {
        guard let file = item as? URL, file.pathExtension == "swift" else {
          continue
        }
        let prefix = root.path + "/"
        guard file.path.hasPrefix(prefix) else { continue }
        found.append(String(file.path.dropFirst(prefix.count)))
      }
    }
    return found.sorted()
  }

  /// Sources whose text names any of the tokens.
  private static func files(containingAny tokens: [String]) throws -> Set<String> {
    var found = Set<String>()
    for relative in Self.swiftFiles() {
      let text = try String(
        contentsOf: root.appending(path: relative), encoding: .utf8
      )
      if tokens.contains(where: text.contains) {
        found.insert(relative)
      }
    }
    return found
  }

  /// Every file that can open a connection or accept one.
  ///
  /// Signing fetches timestamps and revocation material, and
  /// `SigningNetwork` also fetches the EU trusted lists; the relay,
  /// discovery, and server files serve remote card and signing
  /// service builds; the probes are debug-only; the detector runs a
  /// link-local Bonjour self-check; the Mac's permission watch, which
  /// compiles in only with the remote card, browses only once the
  /// holder turns remote use on, and reads no record (hierarchy
  /// specification §5.2, STPA CC-96). The local-network probe
  /// opens UDP connections, which send nothing, to the addresses of the
  /// service the stream dialer is dialling, and the verdict only reads
  /// their states.
  @Test
  internal func trafficCapableApiSetIsListed() throws {
    let actual = try Self.files(
      containingAny: ["URLSession", "NWConnection", "NWListener", "NWBrowser"]
    )
    let expected: Set<String> = [
      "CardCore/Sources/CardCore/LocalNetworkProbe.swift",
      "CardCore/Sources/CardCore/LocalNetworkVerdict.swift",
      "CardCore/Sources/CardCore/StreamRelayBrowser.swift",
      "CardCore/Sources/CardCore/StreamRelayListener.swift",
      "CardCore/Sources/CardCore/StreamRelayPresence.swift",
      "CardCore/Sources/CardCore/StreamRelayRefusals.swift",
      "CardCore/Sources/CardCore/StreamRelaySession.swift",
      "CardCore/Sources/CardCore/StreamSessionListener.swift",
      "Sources/App/DebugBrowseProbe.swift",
      "Sources/App/DebugLocalNetworkProbe.swift",
      "Sources/App/LocalNetworkAccessDetector.swift",
      "Sources/App/LocalNetworkPermissionWatch.swift",
      "Sources/App/ScsServer.swift",
      "Sources/App/SigningNetwork.swift",
      "Sources/App/SigningNetwork+AddressClassification.swift",
      "Sources/App/SigningNetwork+Destination.swift",
      "Sources/App/SigningNetwork+Redirect.swift",
      "Sources/App/SigningNetwork+Response.swift",
    ]
    #expect(
      actual == expected,
      "New network code needs a contract entry in Documentation/design/network-contract.md first."
    )
  }

  /// Isolate the opt-in iPad test from normal launches, physical devices and the LAN.
  @Test
  internal func simulatorScsRequiresDebugIPadAndLoopback() throws {
    func source(_ name: String) throws -> String {
      try String(
        contentsOf: Self.root.appending(path: "Sources/App/\(name).swift"), encoding: .utf8)
    }
    let host = try source("SimulatorScsHost")
    let fixture = try source("SimulatorScsFixture")
    for file in [host, fixture] {
      #expect(file.contains("#if DEBUG && os(iOS) && targetEnvironment(simulator)"))
    }
    #expect(host.contains("UIDevice.current.userInterfaceIdiom == .pad"))
    #expect(host.contains("backend: fixture.reader"))
    #expect(fixture.contains("parameters.requiredLocalEndpoint = NWEndpoint.hostPort("))
    #expect(fixture.contains("host: .ipv4(.loopback), port: port"))
    #expect(fixture.contains("reader = try VirtualScsReader("))
    let entry = try source("RefineIDApp")
    #expect(entry.contains("if args.contains(\"--test-ipad-scs\") {"))
  }

  /// The Mac listens only for opt-in loopback signing or a foreground passport offer.
  @Test
  internal func macOSRestrictsListenersToSigningAndPassportOffers() throws {
    let tls = try String(
      contentsOf: Self.root.appending(path: "Sources/App/ScsTlsConfiguration.swift"),
      encoding: .utf8)
    #expect(tls.contains("parameters.requiredLocalEndpoint = NWEndpoint.hostPort("))
    #expect(tls.contains("host: .ipv4(.loopback), port: port"))
    let actual = try Self.files(
      containingAny: [
        "StreamRelayListener {", "StreamRelayListener(", "StreamSessionListener {",
        "StreamSessionListener(", "NWListener(using",
      ]
    )
    let expected: Set<String> = [
      "CardCore/Sources/CardCore/StreamRelayListener.swift",
      "CardCore/Sources/CardCore/StreamSessionListener.swift",
      "Sources/App/DebugListenProbe.swift",
      "Sources/App/LocalNetworkAccessDetector.swift",
      "Sources/App/MacTravelServer.swift",
      "Sources/App/PairingRelay.swift",
      "Sources/App/PhonePersistentTokenRelay+Stream.swift",
      "Sources/App/ScsServer.swift",
    ]
    #expect(
      actual == expected,
      "A new listener needs a contract entry in Documentation/design/network-contract.md first."
    )
    let gates: [String: String] = [
      // Phone-only sources.
      "Sources/App/LocalNetworkAccessDetector.swift": "#if os(iOS)",
      "Sources/App/PhonePersistentTokenRelay+Stream.swift": "#if os(iOS)",
      // Debug probes.
      "Sources/App/DebugListenProbe.swift": "#if DEBUG",
      // Only a holder opt-in starts the Mac loopback service.
      "Sources/App/ScsServer.swift":
        "#if (FEATURE_SCS && os(macOS)) || (DEBUG && os(iOS) && targetEnvironment(simulator))",
      "Sources/App/MacTravelServer.swift":
        "#if os(macOS) && REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD",
      // The card holder's half of a pairing, compiled only with the
      // remote card.
      "Sources/App/PairingRelay.swift": "#if REFINEID_REMOTE_CARD\n",
    ]
    for (file, gate) in gates {
      let text = try String(contentsOf: Self.root.appending(path: file), encoding: .utf8)
      #expect(text.contains(gate), "\(file) lost its macOS listener gate")
    }
    let passport = try String(
      contentsOf: Self.root.appending(path: "Sources/App/MacTravelServer.swift"), encoding: .utf8)
    #expect(passport.contains("passport == Passport.current"))
    #expect(passport.contains("NSApp.isActive, window?.occlusionState.contains(.visible) == true"))
    #expect(passport.contains("guard source != nil, listener == nil"))
    // Passport pairing is separate from sharing a login card.
    let relay = try String(
      contentsOf: Self.root.appending(path: "Sources/App/PairingRelay.swift"), encoding: .utf8)
    #expect(
      relay.contains("guard SupportedCardTransports.servesRemoteCards || offersPassport else"))
  }

  /// What is advertised on the local network names no device or person.
  ///
  /// Service instance names are random and TXT records carry only the
  /// protocol's own fields, so nothing published identifies a device,
  /// its owner, or a key across networks.
  @Test
  internal func advertisementsCarryNoDeviceIdentity() throws {
    let advertisers = try Self.files(containingAny: ["NWTXTRecord", "txtRecord["])
    #expect(
      advertisers == [
        "CardCore/Sources/CardCore/StreamRelayListener.swift",
        "CardCore/Sources/CardCore/StreamSessionListener.swift",
        "Sources/App/LocalNetworkAccessDetector.swift",
      ],
      "A new advertisement needs a contract entry in Documentation/design/network-contract.md first."
    )
    for file in advertisers {
      let text = try String(contentsOf: Self.root.appending(path: file), encoding: .utf8)
      for identity in ["deviceName", "deviceID", "publicKeyData", "modelName", "UIDevice"] {
        #expect(!text.contains(identity), "\(file) advertises \(identity)")
      }
    }
  }

  /// Production Bluetooth traffic uses the RAPP GATT profile.
  @Test
  internal func legacyBluetoothRelayIsAbsent() throws {
    let actual = try Self.files(containingAny: ["BleRelay", "BleL2CAP", "fi.refineid.ble.v1"])
    #expect(actual.isEmpty)
  }

  /// The `fi.refineid.rapp.ble` GATT link serves sessions and the pairing
  /// offer on the phone, and dials sessions from the requester's held
  /// session and pairing connections from its pairing search
  /// (`Documentation/design/rapp.md`).
  @Test
  internal func bleGattProfileIsWiredWhereTheDecisionSays() throws {
    let actual = try Self.files(containingAny: ["RappBleGattPeripheral", "RappBleGattCentral"])
    let expected: Set<String> = [
      "CardCore/Sources/CardCore/RappBleGattCentral.swift",
      "CardCore/Sources/CardCore/RappBleGattCentral+Delegate.swift",
      "CardCore/Sources/CardCore/RappBleGattCentral+Discovery.swift",
      "CardCore/Sources/CardCore/RappBleGattPeripheral.swift",
      "CardCore/Sources/CardCore/RappBleGattPeripheral+Delegate.swift",
      "CardCore/Sources/CardCore/RappBleGattPeripheral+Links.swift",
      "CardCore/Sources/CardCore/RappHeldRequesterSession+Link.swift",
      "CardCore/Sources/CardCore/RappPairingConnection+Ble.swift",
      "CardCore/Sources/CardCore/RappHeldRequesterSession+Transport.swift",
      "Sources/App/DebugBlePairing.swift",
      "Sources/App/PhonePersistentTokenRelay.swift",
      "Sources/App/PhonePersistentTokenRelay+Ble.swift",
    ]
    #expect(
      actual == expected,
      "Wiring the BLE profile somewhere new needs a decision entry first."
    )
    // The GATT server is the phone's alone, and the command-line pairing
    // over Bluetooth is a development mode.
    let gates: [String: String] = [
      "Sources/App/PhonePersistentTokenRelay+Ble.swift": "#if os(iOS) && REFINEID_LOCAL_CARD",
      "Sources/App/PhonePersistentTokenRelay.swift": "#if os(iOS) && REFINEID_LOCAL_CARD",
      "Sources/App/DebugBlePairing.swift": "#if DEBUG",
    ]
    for (file, gate) in gates {
      let text = try String(contentsOf: Self.root.appending(path: file), encoding: .utf8)
      #expect(text.contains(gate), "\(file) lost its gate")
    }
  }

  /// The one local app-group handoff channel a Mac opens, verified by kernel
  /// peer audit tokens on both sides.
  ///
  /// The RAPP token extension hands CryptoTokenKit operations to the app's
  /// held phone session through it (decisions 2026-10-22). Unauthenticated
  /// `CFMessagePort` APIs are absent across the repository, and the listener
  /// compiles in only with the remote card.
  @Test
  internal func localHandoffPortIsTheOnlyOne() throws {
    let messagePorts = try Self.files(
      containingAny: ["CFMessagePortCreateLocal", "CFMessagePortCreateRemote"]
    )
    #expect(messagePorts.isEmpty)
    let peerTokens = try Self.files(containingAny: ["LOCAL_PEERTOKEN"])
    #expect(peerTokens == ["CardCore/Sources/CardCore/RappHeldSessionHandoff+PeerAuth.swift"])
    let unixSockets = try Self.files(containingAny: ["Darwin.socket(AF_UNIX"])
    #expect(unixSockets == ["CardCore/Sources/CardCore/RappHeldSessionHandoff+SocketIO.swift"])
    let serving = try Self.files(containingAny: ["RappHeldSessionHandoff.serve"])
    #expect(serving == ["Sources/App/HeldSessionHandoffPort.swift"])
    let port = try String(
      contentsOf: Self.root.appending(path: "Sources/App/HeldSessionHandoffPort.swift"),
      encoding: .utf8)
    #expect(port.contains("#if os(macOS)"))
    #expect(port.contains("REFINEID_REMOTE_CARD"))
  }

  /// All Mac configurations allow the requester to use Bluetooth.
  @Test
  internal func macOSBluetoothEntitlement() throws {
    let project = try String(
      contentsOf: Self.root.appending(path: "RefineID.xcodeproj/project.pbxproj"),
      encoding: .utf8)
    #expect(!project.contains("RefineID-Debug.entitlements"))
    let store = try String(
      contentsOf: Self.root.appending(path: "Config/RefineID-Store.entitlements"),
      encoding: .utf8)
    #expect(store.contains("com.apple.security.device.bluetooth"))
  }

  /// Only iOS serves in the background, and both apps declare a Bluetooth purpose.
  @Test
  internal func applicationPlistsMatchTheContract() throws {
    for path in [
      "Config/RefineID-Store-Info.plist",
      "Config/RefineID-iOS-Info.plist",
    ] {
      let data = try Data(contentsOf: Self.root.appending(path: path))
      let plist = try #require(
        try PropertyListSerialization.propertyList(from: data, format: nil)
          as? [String: Any]
      )
      let ats = try #require(plist["NSAppTransportSecurity"] as? [String: Any])
      #expect(ats["NSAllowsArbitraryLoads"] as? Bool == true)
      let exceptions = try #require(ats["NSExceptionDomains"] as? [String: Any])
      let sectigo = try #require(exceptions["timestamp.sectigo.com"] as? [String: Any])
      #expect(sectigo["NSExceptionAllowsInsecureHTTPLoads"] as? Bool == true)
      let bluetoothKeys = plist.keys.filter { $0.hasPrefix("NSBluetooth") }
      #expect(bluetoothKeys == ["NSBluetoothAlwaysUsageDescription"])
      let purpose = try #require(plist["NSBluetoothAlwaysUsageDescription"] as? String)
      #expect(!purpose.isEmpty)
      // Only the iPhone shape that carries the remote card serves from the
      // background, and only over Bluetooth (decisions 2026-10-22).
      let modes = plist["UIBackgroundModes"] as? [String]
      if path == "Config/RefineID-iOS-Info.plist" {
        #expect(modes == ["bluetooth-peripheral"])
      } else {
        #expect(modes == nil, "\(path) declares a background mode")
      }
    }
  }
}

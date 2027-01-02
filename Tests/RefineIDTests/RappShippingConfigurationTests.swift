// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite("RAPP shipping configuration")
internal struct RappShippingConfigurationTests {
  // MARK: Static Properties

  private enum ConfigurationError: Error {
    case missingExtensionAttributes
  }

  private static let classID = "fi.refineid.ReFineID.rapp-token"
  private static let service = "_refineid-stream._tcp"
  private static let testHostConfigurationCount = 4

  // MARK: Static Computed Properties

  private static var root: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  // MARK: Static Functions

  private static func plist(_ path: String) throws -> [String: Any] {
    let data = try Data(contentsOf: root.appending(path: path))
    return try #require(
      PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any])
  }

  private static func extensionAttributes(
    _ plist: [String: Any]
  ) throws -> [String: Any] {
    guard
      let attributes = (plist["NSExtension"] as? [String: Any])?["NSExtensionAttributes"]
        as? [String: Any]
    else {
      throw ConfigurationError.missingExtensionAttributes
    }
    return attributes
  }

  // MARK: Functions

  @Test("RAPP and smart-card drivers have separate CryptoTokenKit classes")
  internal func separateTokenDrivers() throws {
    #expect(PersistentTokenIdentity.classID == Self.classID)

    let reader = try Self.plist("Config/TokenExtension-Info.plist")
    let rapp = try Self.plist("Config/RappTokenExtension-Info.plist")
    let readerAttributes = try Self.extensionAttributes(reader)
    let rappAttributes = try Self.extensionAttributes(rapp)
    #expect(readerAttributes["com.apple.ctk.class-id"] as? String == "fi.refineid.ReFineID.token")
    #expect(
      readerAttributes["com.apple.ctk.driver-class"] as? String
        == "RefineIDTokenExtension.TokenDriver")
    #expect(readerAttributes["com.apple.ctk.token-type"] as? String == "smartcard")
    #expect(rappAttributes["com.apple.ctk.class-id"] as? String == Self.classID)
    #expect(
      rappAttributes["com.apple.ctk.driver-class"] as? String
        == "$(PRODUCT_MODULE_NAME).PersistentTokenDriver")
    #expect(rappAttributes["com.apple.ctk.token-type"] == nil)
  }

  @Test("RAPP extension is a distinct embedded product on both platforms")
  internal func separateRappExtensionTarget() throws {
    let project = try String(
      contentsOf: Self.root.appending(path: "RefineID.xcodeproj/project.pbxproj"),
      encoding: .utf8)
    #expect(project.contains("RefineIDRappTokenExtension"))
    #expect(project.contains(Self.classID))
    #expect(project.contains("RappTokenExtension"))
    #expect(project.contains("Config/RappTokenExtension-iOS.entitlements"))
    let embed = try #require(
      project.split(whereSeparator: \.isNewline).first { line in
        line.contains("RefineIDRappTokenExtension.appex in Embed Foundation Extensions")
      })
    #expect(!embed.contains("platformFilter"))
    #expect(!project.contains("RefineIDRappTokenExtension.appex */; platformFilters"))
  }

  @Test("macOS supports local readers, remote cards and opt-in SCS")
  internal func macOSShipsLocalAndRemoteCards() throws {
    let project = try String(
      contentsOf: Self.root.appending(path: "RefineID.xcodeproj/project.pbxproj"),
      encoding: .utf8)
    #expect(
      project.components(
        separatedBy:
          "\"INFOPLIST_FILE[sdk=macosx*]\" = \"Config/RefineID-Store-Info.plist\";"
      ).count - 1 == 4)
    #expect(
      project.components(
        separatedBy:
          "\"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]\" = \"Config/RefineID-Store.entitlements\";"
      ).count - 1 == 4)
    #expect(!project.contains("RefineID-Debug.entitlements"))
    #expect(!project.contains("Sources/Settings.bundle in Resources"))
    let settingsCopy = try #require(
      project.split(whereSeparator: \.isNewline).first { line in
        line.contains("Sources/Settings.bundle in Copy iOS Resources")
      })
    #expect(settingsCopy.contains("platformFilter = ios"))
    #expect(!settingsCopy.contains("platformFilters"))
    let store = try Self.plist("Config/RefineID-Store.entitlements")
    #expect(store["com.apple.security.device.bluetooth"] as? Bool == true)
    #expect(store["com.apple.security.network.client"] as? Bool == true)
    #expect(store["com.apple.security.network.server"] as? Bool == true)
    let features = try String(
      contentsOf: Self.root.appending(path: "Config/Features.xcconfig"), encoding: .utf8)
    #expect(
      features.contains(
        "REFINEID_FEATURES = FEATURE_CONTACTLESS FEATURE_TIMESTAMP_CONFIG "
          + "FEATURE_PDF_STAMP FEATURE_DOCUMENT_VERIFICATION\n"))
    // The macOS override is an assignment, not a comment, and there is
    // exactly one of it.
    let assignments = features.split(separator: "\n")
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.hasPrefix("//") }
    #expect(
      assignments.filter { $0.hasPrefix("REFINEID_FEATURES[sdk=macosx*] =") }
        == [
          "REFINEID_FEATURES[sdk=macosx*] = FEATURE_CONTACTLESS FEATURE_PDF_STAMP "
            + "FEATURE_DOCUMENT_VERIFICATION FEATURE_SCS"
        ])
    #expect(
      assignments.filter { $0.hasPrefix("REFINEID_REMOTE_CARD_FEATURE") }
        == ["REFINEID_REMOTE_CARD_FEATURE = REFINEID_REMOTE_CARD"])
    #expect(features.contains("REFINEID_ACTIVATION_FEATURE = FEATURE_CARD_ACTIVATION"))
  }

  @Test("Organization cards and contactless reading are enabled across platforms")
  internal func organizationCardsAndContactlessAreEnabled() throws {
    let features = try String(
      contentsOf: Self.root.appending(path: "Config/Features.xcconfig"), encoding: .utf8)
    #expect(
      features.contains(
        "REFINEID_ORGANIZATION_CARD_FEATURE = FEATURE_ORGANIZATION_CARD\n"))
    #expect(
      features.contains(
        "REFINEID_FEATURES[sdk=macosx*] = FEATURE_CONTACTLESS FEATURE_PDF_STAMP "
          + "FEATURE_DOCUMENT_VERIFICATION FEATURE_SCS\n"))
  }

  @Test("macOS declares the remote card service and usage descriptions")
  internal func macOSDeclaresRemoteCardServices() throws {
    let store = try Self.plist("Config/RefineID-Store-Info.plist")
    #expect(store["NSBonjourServices"] as? [String] == [Self.service])
    #expect((store["NSLocalNetworkUsageDescription"] as? String)?.isEmpty == false)
    #expect((store["NSBluetoothAlwaysUsageDescription"] as? String)?.isEmpty == false)
  }

  @Test("macOS and iOS declare Viewer/Alternate document types and ASiC-E/BDOC container types")
  internal func macOSAndIOSDeclareDocumentViewerAndContainerTypes() throws {
    let expectedDocumentTypes = Set(["com.adobe.pdf", "org.etsi.asic-e", "ee.ria.bdoc"])
    let expectedImportedTypes = Set(["org.etsi.asic-e", "ee.ria.bdoc"])
    for path in ["Config/RefineID-Store-Info.plist", "Config/RefineID-iOS-Info.plist"] {
      let plist = try Self.plist(path)
      let documentTypes = try #require(plist["CFBundleDocumentTypes"] as? [[String: Any]])
      let contentTypes = Set(
        documentTypes.flatMap { entry -> [String] in
          guard entry["CFBundleTypeRole"] as? String == "Viewer",
            entry["LSHandlerRank"] as? String == "Alternate"
          else { return [] }
          return entry["LSItemContentTypes"] as? [String] ?? []
        })
      #expect(expectedDocumentTypes.isSubset(of: contentTypes))
      let imported = try #require(plist["UTImportedTypeDeclarations"] as? [[String: Any]])
      #expect(
        Set(imported.compactMap { $0["UTTypeIdentifier"] as? String }) == expectedImportedTypes)
    }
  }

  @Test("RAPP network declarations are present in shipping containers")
  internal func networkDeclarations() throws {
    for path in [
      "Config/RefineID-iOS-Info.plist",
      "Config/RappTokenExtension-Info.plist",
    ] {
      let plist = try Self.plist(path)
      #expect(plist["NSLocalNetworkUsageDescription"] is String)
      let services = try #require(plist["NSBonjourServices"] as? [String])
      #expect(services.contains(Self.service))
    }

    let rappIOS = try Self.plist("Config/RappTokenExtension-iOS.entitlements")
    #expect(rappIOS["keychain-access-groups"] is [Any])
    #expect(
      rappIOS["com.apple.security.application-groups"] as? [String] == [
        "group.fi.refineid.RefineID"
      ])
    #expect(rappIOS["com.apple.security.smartcard"] == nil)
    #expect(rappIOS["com.apple.security.network.client"] == nil)

    let app = try Self.plist("Config/RefineID-Store.entitlements")
    let remote = try Self.plist("Config/RappTokenExtension.entitlements")
    #expect(remote["com.apple.security.network.client"] as? Bool == true)
    #expect(remote["com.apple.security.network.server"] == nil)
    #expect(remote["com.apple.security.device.bluetooth"] == nil)
    let groups = try #require(app["keychain-access-groups"] as? [String])
    #expect(groups == ["$(AppIdentifierPrefix)fi.refineid.ReFineID"])
    #expect(remote["keychain-access-groups"] as? [String] == groups)
    let safari = try Self.plist("Config/SafariExtension.entitlements")
    #expect(safari["com.apple.security.network.server"] == nil)

    let reader = try Self.plist("Config/TokenExtension.entitlements")
    #expect(reader["com.apple.security.smartcard"] as? Bool == true)
    #expect(reader["com.apple.security.network.client"] == nil)
    #expect(reader["com.apple.security.network.server"] == nil)

    let rapp = try Self.plist("Config/RappTokenExtension.entitlements")
    #expect(rapp["com.apple.security.smartcard"] == nil)
    #expect(rapp["keychain-access-groups"] is [Any])
  }

  @Test("Release inspection enforces the separate RAPP archive topology")
  internal func releaseInspectionTopology() throws {
    let source = try String(
      contentsOf: Self.root.appending(
        path: "Scripts/apple-app-store-connect-release-manager.swift"),
      encoding: .utf8)
    #expect(source.contains("RefineIDRappTokenExtension.appex"))
    #expect(source.contains("fi.refineid.ReFineID.rapp-token"))
    #expect(source.contains("RAPP and direct-reader entitlements are separated"))
    #expect(!source.contains("network entitlements match the gated-relay shape"))
    #expect(source.components(separatedBy: "hasRapp: true").count - 1 == 2)
    #expect(!source.contains("hasRapp: false"))
    #expect(source.contains("RAPP requester must not listen"))
    #expect(source.contains("Mac app requires Bluetooth for RAPP and network.server for SCS"))
    #expect(source.contains("NSBluetoothAlwaysUsageDescription missing from the containing app"))
    #expect(source.contains("NSBonjourServices present without the remote card"))
    #expect(source.contains("NSBluetoothAlwaysUsageDescription present without the remote card"))
    #expect(source.contains("network.server entitlement present without the remote card"))
    #expect(source.contains("bluetooth entitlement present without the remote card"))
    #expect(source.contains("CoreBluetooth linked without the remote card"))
    #expect(
      source.contains(
        "CFBundleDocumentTypes missing required Viewer/Alternate verification types on macOS"))
    #expect(source.contains("ee.ria.bdoc UTI missing on macOS; BDOC verification needs it"))
    #expect(
      source.contains(
        "org.etsi.asic-e UTI missing on macOS; ASiC-E signing and verification need it"))
    #expect(source.contains("Settings.bundle present on macOS"))
    #expect(source.contains("Settings.bundle missing from the iOS app"))
    #expect(source.contains("guard releaseSupportsUniversalApp(appPlist)"))
    #expect(source.contains("requirements.contains(\"arm64\"), !requirements.contains(\"nfc\")"))
    #expect(source.contains("universal iPhone and iPad artifact requiring iOS 26.0 and arm64"))
  }

  @Test("Test host listens on loopback and shares no state")
  internal func testHostListensWithoutSharedState() throws {
    let host = try Self.plist("Config/RefineIDTestHost.entitlements")
    #expect(host["com.apple.security.network.server"] as? Bool == true)
    #expect(host["com.apple.security.application-groups"] == nil)
    #expect(host["keychain-access-groups"] == nil)
    let project = try String(
      contentsOf: Self.root.appending(path: "RefineID.xcodeproj/project.pbxproj"),
      encoding: .utf8)
    #expect(
      project.components(
        separatedBy: "CODE_SIGN_ENTITLEMENTS = Config/RefineIDTestHost.entitlements;"
      ).count - 1 == Self.testHostConfigurationCount)
  }
}

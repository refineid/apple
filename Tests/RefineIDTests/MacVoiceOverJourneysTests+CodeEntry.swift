// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import AppKit
  import Foundation
  import SwiftUI
  import Testing

  @testable import RefineIDTestHost

  extension MacVoiceOverJourneysTests {
    @Test("Accessibility snapshots omit even plain text entry values")
    internal func textEntryValuesRemainPrivate() async throws {
      let nodes = await Self.inspect(
        TextField("Example", text: .constant("placeholder")).accessibilityIdentifier("exampleField")
      )
      let field = try #require(nodes.first { $0.identifier == "exampleField" })
      #expect(field.role == .textField)
      #expect(field.value.isEmpty)
      #expect(!field.description.contains("placeholder"))
    }

    #if FEATURE_CONTACTLESS
      @Test("The passport panel exposes the card access field without a reader")
      internal func passportPanelExposesAccessField() async {
        let nodes = await Self.inspect(PassportCardSection())
        let label = String(localized: "Card Access Number (CAN)")
        #expect(nodes.filter { $0.role == .textField }.count == 1)
        #expect(
          nodes.contains { node in
            node.identifier == "passportCardAccessNumber" && node.isEnabled
              && node.role == .textField && node.isSecure && node.label.contains(label)
          })
      }
    #endif

    #if REFINEID_REMOTE_CARD
      @Test("The phone pairing prompt exposes a standard text field")
      internal func pairingPromptExposesCodeField() async {
        let nodes = await Self.inspect(RemotePairingPromptView())
        let label = String(localized: "Phone pairing code")
        #expect(nodes.filter { $0.role == .textField }.count == 1)
        #expect(
          nodes.contains { node in
            node.identifier == "pairingCodeField" && node.isEnabled
              && node.role == .textField && !node.isSecure && node.label.contains(label)
          })
      }
    #endif
  }

#endif

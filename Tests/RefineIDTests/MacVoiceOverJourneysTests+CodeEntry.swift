// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import AppKit
  import CardCore
  import Foundation
  import SwiftUI
  import Testing

  @testable import RefineIDTestHost

  extension MacVoiceOverJourneysTests {
    private static func secureField(in view: NSView) -> NSSecureTextField? {
      if let field = view as? NSSecureTextField { return field }
      return view.subviews.lazy.compactMap { secureField(in: $0) }.first
    }

    private static func hiddenEditor(in view: NSView) -> HiddenCodeEditor? {
      if let editor = view as? HiddenCodeEditor { return editor }
      return view.subviews.lazy.compactMap { hiddenEditor(in: $0) }.first
    }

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

    @Test("A card access number stays visible in the code boxes")
    internal func cardAccessNumberStaysVisible() throws {
      let boxes = CodeBoxesField(
        label: "Card Access Number (CAN)",
        identifier: "cardAccessNumber",
        caption: nil,
        length: CardAccessNumber.digitCount,
        groupSize: nil,
        text: .constant("123456"),
        refused: .constant(false),
        filter: { $0 },
        onComplete: { _ in
          // This check reads the visible field. It does not submit.
        }
      )
      let hosting = NSHostingView(rootView: boxes)
      hosting.layoutSubtreeIfNeeded()
      #expect(Self.secureField(in: hosting) == nil)
      let editor = try #require(Self.hiddenEditor(in: hosting))
      #expect(editor.accessibilityRole() == .textField)
      #expect(editor.accessibilityRoleAttribute() == .textField)
      #expect(editor.accessibilitySubrole() != .secureTextField)
      #expect(editor.accessibilityValue() == "123456")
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
              && node.role == .textField && !node.isSecure && node.label.contains(label)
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

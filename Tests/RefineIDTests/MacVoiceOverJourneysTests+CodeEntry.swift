// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import AppKit
  import CardCore
  import Foundation
  import SwiftUI
  import Testing

  @testable import RefineIDTestHost

  extension MacVoiceOverJourneysTests {
    private static func concealedEditor(in view: NSView) -> HiddenCodeEditor? {
      if let editor = view as? HiddenCodeEditor { return editor }
      return view.subviews.lazy.compactMap { concealedEditor(in: $0) }.first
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

    @Test("A concealed code keeps its digits out of the accessibility value")
    internal func concealedCodeHidesItsDigits() throws {
      let boxes = CodeBoxesField(
        label: "Card Access Number (CAN)",
        identifier: "concealedCode",
        caption: nil,
        length: CardAccessNumber.digitCount,
        groupSize: nil,
        concealed: true,
        text: .constant("123456"),
        refused: .constant(false),
        filter: { $0 },
        onComplete: { _ in
          // This check reads the accessibility value. It does not submit.
        }
      )
      let hosting = NSHostingView(rootView: boxes)
      hosting.layoutSubtreeIfNeeded()
      let editor = try #require(Self.concealedEditor(in: hosting))
      let value = editor.accessibilityValue() ?? ""
      editor.selectAll(nil)
      let selected = editor.accessibilitySelectedText() ?? ""
      let range = NSRange(location: 0, length: CardAccessNumber.digitCount)
      let spoken = editor.accessibilityString(for: range) ?? ""
      let attributed = editor.accessibilityAttributedString(for: range)?.string ?? ""
      let mask = String(repeating: "\u{F79A}", count: CardAccessNumber.digitCount)
      #expect(editor.accessibilitySubrole() == .secureTextField)
      #expect(value == mask)
      #expect(selected == mask)
      #expect(spoken == mask)
      #expect(attributed == mask)
      #expect(editor.accessibilityRTF(for: range) == nil)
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

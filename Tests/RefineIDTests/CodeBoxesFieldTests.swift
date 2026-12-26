// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD

  import CardCore
  import Testing

  @testable import RefineIDTestHost

  /// What one edit of a box field keeps, and when it submits.
  @Suite
  internal struct CodeBoxesFieldTests {
    private enum Fixture {
      static let length = RappPairingCode.codeLength

      static func filter(_ typed: String) -> String {
        #if os(iOS)
          PairingCodeEntryField.limitedCode(typed)
        #else
          RemotePairingPromptView.limitedCode(typed)
        #endif
      }
    }

    @Test
    internal func partialEntryDoesNotSubmit() {
      let edit = CodeBoxesField.edit(
        from: "7K", to: "7KX", length: Fixture.length, filter: Fixture.filter)
      #expect(edit == CodeBoxesField.Edit(text: "7KX", completes: false))
    }

    @Test
    internal func lastCharacterSubmits() {
      let edit = CodeBoxesField.edit(
        from: "7KX4M", to: "7KX4M9", length: Fixture.length, filter: Fixture.filter)
      #expect(edit == CodeBoxesField.Edit(text: "7KX4M9", completes: true))
    }

    @Test
    internal func pastedCodeIsCleanedAndSubmits() {
      let edit = CodeBoxesField.edit(
        from: "", to: "7k x4-m9", length: Fixture.length, filter: Fixture.filter)
      #expect(edit == CodeBoxesField.Edit(text: "7KX4M9", completes: true))
    }

    @Test
    internal func refilteringAFullCodeDoesNotSubmitAgain() {
      let edit = CodeBoxesField.edit(
        from: "7k x4-m9", to: "7KX4M9", length: Fixture.length, filter: Fixture.filter)
      #expect(!edit.completes)
    }

    #if os(iOS)
      @Test
      internal func rejectedEditsKeepThePreviousPairButDeletionClearsIt() {
        for input in ["23I", "23!", "2345678"] {
          let edit = CodeBoxesField.edit(
            from: "23", to: input, length: Fixture.length, filter: Fixture.filter)
          #expect(edit == CodeBoxesField.Edit(text: "23", completes: false))
        }
        let cleared = CodeBoxesField.edit(
          from: "23", to: "", length: Fixture.length, filter: Fixture.filter)
        #expect(cleared == CodeBoxesField.Edit(text: "", completes: false))
      }

      @Test
      internal func unrelatedPasteCannotStartPairing() {
        let paddingLength = 100
        let oversized = String(repeating: " ", count: paddingLength) + "234567"
        for input in ["Code: 234567", "2345678", "23!4567", oversized] {
          let edit = CodeBoxesField.edit(
            from: "", to: input, length: Fixture.length, filter: Fixture.filter)
          #expect(edit == CodeBoxesField.Edit(text: "", completes: false))
        }
      }
    #else
      @Test
      internal func overlongInputStopsAtTheLastBox() {
        let edit = CodeBoxesField.edit(
          from: "7KX4M9", to: "7KX4M9A", length: Fixture.length, filter: Fixture.filter)
        #expect(edit == CodeBoxesField.Edit(text: "7KX4M9", completes: false))
      }

      @Test
      internal func accessNumberKeepsDigitsOnly() {
        let edit = CodeBoxesField.edit(
          from: "", to: "12a3 456", length: CardAccessNumber.digitCount,
          filter: LimitedDigits.cardAccessNumber)
        #expect(edit == CodeBoxesField.Edit(text: "123456", completes: true))
      }

      @Test
      internal func initialFieldFocusSettleCompletes() async {
        await InitialFieldFocus.settle()
      }
    #endif
  }

#endif

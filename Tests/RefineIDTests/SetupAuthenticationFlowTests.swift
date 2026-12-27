// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD
  import CardCore

  import Foundation
  import Testing

  @testable import RefineIDTestHost

  /// When the setup authentication prompt starts its NFC hold by itself:
  /// a personal card's six digits complete it, while an organization
  /// card's PIN 1 only completes at its longest length.
  internal struct SetupAuthenticationFlowTests {
    /// A fictitious entry of a personal card's length.
    private static let sixDigits = "246813"

    /// A fictitious entry of an organization card's shortest PIN 1.
    private static let fourDigits = "2468"

    /// A fictitious entry one digit short of the longest PIN 1.
    private static let elevenDigits = String(twelveDigits.dropLast())

    /// A fictitious entry of an organization card's longest PIN 1.
    private static let twelveDigits = "246813579135"

    /// One digit beyond the longest PIN 1.
    private static let thirteenDigits = twelveDigits + "7"

    @Test
    internal func buttonWaitsForTheSelectedCredential() {
      #expect(
        SetupAuthenticationFlow.canSubmit(digitCount: Self.fourDigits.count, kind: .organization))
      #expect(
        !SetupAuthenticationFlow.canSubmit(digitCount: Self.fourDigits.count, kind: .personal))
      #expect(SetupAuthenticationFlow.canSubmit(digitCount: Self.sixDigits.count, kind: .personal))
      #expect(
        !SetupAuthenticationFlow.canSubmit(
          digitCount: Self.thirteenDigits.count, kind: .organization))
    }

    @Test
    internal func sixthDigitStartsPersonalHold() {
      #expect(
        SetupAuthenticationFlow.automaticEntry(digits: Self.sixDigits, kind: .personal)?.kind
          == .personal
      )
    }

    @Test(arguments: [
      "", String(sixDigits.prefix(1)), String(sixDigits.dropLast()), twelveDigits, thirteenDigits,
    ])
    internal func anythingElseWaitsForTheButtonInPersonalMode(digits: String) {
      #expect(
        SetupAuthenticationFlow.automaticEntry(digits: digits, kind: .personal) == nil
      )
    }

    @Test(arguments: [String(sixDigits.dropLast()) + "a", "abcdef"])
    internal func nonDigitsNeverStartAPersonalHold(digits: String) {
      #expect(
        SetupAuthenticationFlow.automaticEntry(digits: digits, kind: .personal) == nil
      )
    }

    @Test
    internal func twelfthDigitStartsOrganizationHold() {
      #expect(
        SetupAuthenticationFlow.automaticEntry(digits: Self.twelveDigits, kind: .organization)?.kind
          == .organization
      )
    }

    @Test(arguments: [fourDigits, sixDigits, elevenDigits])
    internal func shorterPinWaitsForTheButtonInOrganizationMode(digits: String) {
      #expect(
        SetupAuthenticationFlow.automaticEntry(digits: digits, kind: .organization) == nil
      )
    }

    @Test(arguments: [thirteenDigits, elevenDigits + "a"])
    internal func overlongEntryNeverStartsAnOrganizationHold(digits: String) {
      #expect(
        SetupAuthenticationFlow.automaticEntry(digits: digits, kind: .organization) == nil
      )
    }
  }

#endif

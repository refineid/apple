// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

#if REFINEID_LOCAL_CARD
  /// Submit a full CAN or a maximum-length PIN 1 automatically.
  ///
  /// The holder can submit a shorter valid PIN 1 with the button.
  internal enum SetupAuthenticationFlow {
    /// Enable the button when the editor reaches a valid length.
    internal static func canSubmit(digitCount: Int, kind: ContactlessCardKind) -> Bool {
      switch kind {
      case .personal:
        digitCount == CardAccessNumber.digitCount
      case .organization:
        (Pin1.minimumDigitCount...Pin1.maximumDigitCount).contains(digitCount)
      }
    }

    internal static func automaticEntry(
      digits: String, kind: ContactlessCardKind
    ) -> CardPriming.SetupEntry? {
      let completeLength = kind == .personal ? CardAccessNumber.digitCount : Pin1.maximumDigitCount
      guard digits.utf8.count == completeLength else { return nil }
      return CardPriming.SetupEntry(digits: digits, kind: kind)
    }
  }
#endif

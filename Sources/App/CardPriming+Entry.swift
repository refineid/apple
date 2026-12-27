// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD

  import CardCore
  import Foundation

  extension CardPriming {
    /// A setup credential bound to the selected card kind at entry time.
    ///
    /// Reflection never exposes the credential, and neither kind can be
    /// reinterpreted as the other after a card response or setting change.
    internal enum SetupCredential: Sendable {
      case personal(CardAccessNumber)
      case organization(Pin1Entry)
    }

    internal struct SetupEntry: Sendable, CustomReflectable {

      private let credential: SetupCredential

      internal var kind: ContactlessCardKind {
        switch credential {
        case .personal:
          .personal
        case .organization:
          .organization
        }
      }

      internal var customMirror: Mirror {
        Mirror(self, children: [])
      }

      /// Digits from a dismissed prompt must never change credential roles.
      internal init?(
        digits: String, displayedKind: ContactlessCardKind, selectedKind: ContactlessCardKind
      ) {
        guard displayedKind == selectedKind else { return nil }
        self.init(digits: digits, kind: displayedKind)
      }

      internal init?(digits: String, kind: ContactlessCardKind) {
        switch kind {
        case .personal:
          guard let number = CardAccessNumber(digits: digits) else { return nil }
          credential = .personal(number)
        case .organization:
          guard let pin = Pin1Entry(digits: digits) else { return nil }
          credential = .organization(pin)
        }
      }

      internal func personalAccessNumber() -> CardAccessNumber? {
        guard case .personal(let number) = credential else { return nil }
        return number
      }

      internal func organizationPin1() -> Pin1Entry? {
        guard case .organization(let pin) = credential else { return nil }
        return pin
      }
    }
  }

#endif

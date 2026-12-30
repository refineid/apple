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
    private enum SetupCredential: Sendable {
      case personal(CardAccessNumber)
      case organization(Pin1Entry)
    }

    internal enum SetupTarget {
      case identity
      case passport
      case incompatible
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

      internal init(access: CardAccessNumber) {
        credential = .personal(access)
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

      /// A positive passport match precedes any eID command or credential use.
      ///
      /// An unknown ATR still needs application discovery on the original eID path.
      internal func target(answerToReset: Data) -> SetupTarget {
        guard !answerToReset.isEmpty else { return .identity }
        guard let atr = AnswerToReset(bytes: answerToReset) else { return .incompatible }
        guard let model = FineidCardModel.classify(answerToReset: atr) else {
          if kind == .personal,
            FineidCardModel.travelAccess(answerToReset: answerToReset) == .blocked
          {
            return .incompatible
          }
          return .identity
        }
        let document = DocumentKind(model: model)
        switch credential {
        case .personal:
          guard document.capabilities.unsealCredential == .personalCan else { return .incompatible }
          return document == .finnishPassport ? .passport : .identity
        case .organization:
          return document.capabilities.unsealCredential == .organizationCredential
            ? .identity : .incompatible
        }
      }

      /// A selection change revokes a pending submission without reinterpreting it.
      internal func matches(_ selection: ContactlessCardKind) -> Bool {
        kind == selection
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

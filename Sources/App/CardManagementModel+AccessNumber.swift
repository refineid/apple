// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

extension CardManagementModel {
  /// Identity belongs to one submission, even when two submissions have the same digits.
  ///
  /// A two-step reset must stop if its original offer was replaced between commands.
  internal final class AccessNumberOffer {
    internal let number: CardAccessNumber

    internal init(_ number: CardAccessNumber) {
      self.number = number
    }
  }

  private var operationNumber: AccessNumberOffer? {
    cardAccessNumber.isEmpty ? providedNumber : editorNumber
  }

  internal var offeredCardAccessNumber: CardAccessNumber? { currentOffer?.number }

  internal var currentOffer: AccessNumberOffer? {
    #if os(macOS) && FEATURE_CONTACTLESS
      readerNumber(for: CardSelection.shared.requestDocument)
    #else
      transport == .nearField ? operationNumber : nil
    #endif
  }

  #if os(macOS) && FEATURE_CONTACTLESS
    internal func readerNumber(for document: DocumentID?) -> AccessNumberOffer? {
      if let activationNumber {
        guard activationNumber.document == document else { return nil }
        return activationNumber.offer
      }
      return operationNumber
    }
  #endif
}

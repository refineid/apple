// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

extension CardManagementModel {
  private var operationNumber: String? {
    cardAccessNumber.isEmpty ? providedNumber : cardAccessNumber
  }

  internal var offeredCardAccessNumber: String? {
    #if os(macOS) && FEATURE_CONTACTLESS
      readerNumber(for: CardSelection.shared.requestDocument)
    #else
      transport == .nearField ? operationNumber : nil
    #endif
  }

  #if os(macOS) && FEATURE_CONTACTLESS
    internal func readerNumber(for document: DocumentID?) -> String? {
      if let activationNumber {
        guard activationNumber.document == document else { return nil }
        return activationNumber.digits
      }
      return operationNumber?.count == CardAccessNumber.digitCount ? operationNumber : nil
    }
  #endif
}

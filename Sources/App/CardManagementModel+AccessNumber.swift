// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

extension CardManagementModel {
  internal var offeredCardAccessNumber: String? {
    #if os(macOS) && FEATURE_CONTACTLESS
      readerNumber(for: CardSelection.shared.requestDocument)
    #else
      transport == .nearField ? cardAccessNumber : nil
    #endif
  }

  #if os(macOS) && FEATURE_CONTACTLESS
    internal func readerNumber(for document: DocumentID?) -> String? {
      if let activationNumber {
        guard activationNumber.document == document else { return nil }
        return activationNumber.digits
      }
      return cardAccessNumber.count == CardAccessNumber.digitCount ? cardAccessNumber : nil
    }
  #endif
}

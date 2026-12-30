// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension CardManagementModel {
  /// A PIN or PUK opens this channel only for the selected organization card.
  internal var usesOrganizationPACE: Bool {
    #if os(iOS) && REFINEID_LOCAL_CARD
      transport == .nearField && pinLengths?.numbering == .organization
        && OrganizationCardStore.kind() == .organization
    #else
      false
    #endif
  }

  internal var unreadableCardMessage: String {
    if transport == .nearField {
      return String(
        localized:
          "The card could not be read over NFC. Check its card access number and try again.")
    }
    #if os(iOS)
      if request.isCurrent { return String(localized: "Could not read the card.") }
    #endif
    return String(localized: "No readable card. Connect a reader and insert the card.")
  }

  internal var canContactCard: Bool {
    if transport == .reader { return true }
    #if os(iOS) && REFINEID_LOCAL_CARD
      if OrganizationCardStore.kind() == .organization || pinLengths?.numbering == .organization {
        return usesOrganizationPACE
      }
    #endif
    return offeredCardAccessNumber != nil
  }

  #if os(iOS)
    internal func refreshReader(activation: Bool) async {
      guard transport == .reader, request.isCurrent else { return }
      await CardRequest.$current.withValue(request) {
        if activation {
          #if FEATURE_CARD_ACTIVATION
            await detectActivation()
          #endif
        } else {
          await refresh()
        }
      }
    }
  #endif
}

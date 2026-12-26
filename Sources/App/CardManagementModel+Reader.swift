// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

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

  internal var canContactCard: Bool {
    if transport == .reader { return true }
    #if os(iOS) && REFINEID_LOCAL_CARD
      if OrganizationCardStore.kind() == .organization || pinLengths?.numbering == .organization {
        return usesOrganizationPACE
      }
    #endif
    return offeredCardAccessNumber?.count == CardAccessNumber.digitCount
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

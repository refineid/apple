// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

extension CardCredentialsView {
  /// What the screen shows: exactly one of these.
  internal enum ScreenMode: Equatable {
    /// A card is against the phone; nothing else shows until it leaves.
    case holding(ContactlessCardKind)
    /// Cards in an attached reader named their holders.
    case readerIdentity
    /// No antenna: a card is reached only through a paired phone.
    case remoteOnly
    /// The phone registered this holder.
    case identity(holder: String)
    /// The fields that set a card up.
    case setup
  }

  /// Where a row leads when nothing has to happen first.
  ///
  /// PIN management is not a route: it classifies the card before it
  /// opens, so the flow state carries its destination, and signing
  /// from an identity travels that way too. Signing from setup is a
  /// plain route instead: a flow-state destination re-presents itself
  /// after the system back button, which would cover whatever opens
  /// next.
  internal enum Route: Hashable {
    #if FEATURE_DOCUMENT_VERIFICATION
      case verifyDocuments(URL)
    #endif
    case remoteAccess
    case authenticate
    case signDocuments([URL])
    case travelDocument
  }

  #if os(iOS)
    internal enum DocumentAction {
      case sign
      #if FEATURE_DOCUMENT_VERIFICATION
        case verify
      #endif
    }
  #endif

  /// A registered organization identity opens management without a CAN.
  ///
  /// The selected operation supplies its own PACE credential on the next hold.
  internal var managesOrganizationOverNFC: Bool {
    #if os(iOS) && REFINEID_LOCAL_CARD
      effectiveOrganizationCardEnabled && offersNearField && !hasReaderIdentity && hasIdentity
    #else
      false
    #endif
  }

  /// The form uses the FINEID bounds until the authenticated session
  /// reads the card's own directory and validates the operation.
  internal var managementLengths: CardPinLengths? {
    if hasReaderIdentity { return nil }
    if managesOrganizationOverNFC { return .notListed(numbering: .organization) }
    return model.pinLengths
  }

  /// Select a credential for this operation without populating the editor.
  ///
  /// These routes can establish and verify their own card session, so they
  /// become available at a personal card's six digits without requiring
  /// an earlier NFC read.
  internal var managementCardAccessNumber: String? {
    #if os(iOS)
      guard !effectiveOrganizationCardEnabled else { return nil }
    #endif
    if !cardAccessNumberEntry.isEmpty {
      return isCardAccessNumberEntryComplete ? cardAccessNumberEntry : nil
    }
    #if os(iOS)
      if isDemonstration { return demoMode.displayedCardAccessNumber }
    #endif
    return CardCredentialStore.accessNumberForOperation()
  }

  #if os(iOS)
    /// A hold that led to activation or recovery takes priority over an older saved card.
    internal var managementNumber: CardAccessNumber? {
      guard cardSelection.kind == .personal else { return nil }
      return setupAccessNumber ?? managementCardAccessNumber.flatMap(CardAccessNumber.init(digits:))
    }
  #endif

  /// The one thing the screen is showing.
  internal var mode: ScreenMode {
    if let activeHoldKind {
      .holding(activeHoldKind)
    } else if hasReaderIdentity {
      .readerIdentity
    } else if !offersNearField {
      .remoteOnly
    } else if let identityHolder {
      .identity(holder: identityHolder)
    } else {
      .setup
    }
  }
}

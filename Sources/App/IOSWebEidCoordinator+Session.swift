// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Foundation

  extension IOSWebEidCoordinator {
    internal struct ActiveSession: Equatable {
      internal let request: WebEidBridgeRequest
      internal let numbering: CredentialReferenceSet
      internal let pinLengths: CardPinLengths
      internal let hasStoredCardAccessNumber: Bool
      internal var requiresCardAccessNumberEntry: Bool
      internal var retryMessage: String?
      internal var isBusy: Bool
      #if REFINEID_REMOTE_CARD
        internal var phone: RemoteWebEidLogin?
      #endif
    }

    internal enum Phase: Equatable {
      case idle
      case prompting(ActiveSession)
      case blockingNotice(origin: String, title: String, message: String)
      case completed(origin: String, title: String)
    }

    internal struct PrimedContext: Equatable {
      internal let numbering: CredentialReferenceSet
      internal let hasStoredCan: Bool
    }
  }
#endif

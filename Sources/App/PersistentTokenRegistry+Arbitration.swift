// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine
  import RappRequester

  extension PersistentTokenRegistry {
    /// Release the app's idle stream before suspension.
    ///
    /// The token can use the offer during its normal grace and must recheck the card.
    internal func setRequesterBackgrounded(_ background: Bool) {
      guard sessionSlot.inBackground != background else { return }
      sessionSlot.inBackground = background
      if background {
        yieldIdleSession()
      } else if presence != nil {
        openHolderSession()
      }
    }

    internal func yieldIdleSession() {
      if sessionSlot.shouldYield { closeHolderSession() }
    }

    /// Suspend the requester until all external reader slots are known empty.
    ///
    /// The physical reader has absolute priority over RAPP remote tokens and connections.
    /// A reader card suspends remote use while it is present (hierarchy
    /// specification §5.2, CC-102):
    /// - This computer withdraws: an open session with the phone closes
    ///   with `service_withdrawn` (RAPP v26.12.28 §4.5 item 8), the phone's
    ///   identity and any displaced configurations leave, and nothing
    ///   browses, scans or dials.
    /// - The switch and the pairings stay as they are; its watches stop.
    /// When the reader card leaves, remote use resumes as it was: with a
    /// pairing the phone is followed again without a code, and with none
    /// the code entry is offered again.
    internal func readerPriorityChanged(blocksPhone: Bool) {
      #if os(macOS) && REFINEID_REMOTE_CARD
        RemoteUseSwitch.shared.suspend(blocksPhone)
      #endif
      guard Self.dialsPhones else {
        Self.withdrawPublishedIdentity()
        return
      }
      if blocksPhone {
        withdraw()
        _ = DriverConfiguredCredentials.dropDisplacedRemoteCardConfigurations()
        #if DEBUG
          print(
            "[persistent-token] reader priority; remote identity withdrawn and wireless passive"
          )
          fflush(stdout)
        #endif
      } else if Self.followsPhone {
        start()
      }
    }

    /// A reader mint may erase the token.
    ///
    /// Only the original phone can
    /// restore the cached leaf, even if a second phone sees the same card.
    internal func canRestoreOffer() -> Bool {
      guard let session = holderSession else { return false }
      let published = Self.publishedPairID()
      guard published != nil || Self.publishedCertificateDER() == nil else { return false }
      return RemoteIdentityOffer.canRestore(
        session: session.pairID, cached: certificatePairID, published: published,
        hasCachedLeaf: certificateDER != nil)
    }

    /// Writes the borrowed certificate again if this process still holds it.
    ///
    /// The physical reader has absolute priority. When a reader card is
    /// present, or remote use is off, remote identities are withdrawn.
    /// Nothing is written unless the phone's open session says a card is
    /// present, and an identity is offered only for the card that session
    /// names: one published for another card is withdrawn, to be read
    /// afresh (RAPP v26.12.28 §8.4 items 2 and 3).
    internal func ensurePublished() {
      guard Self.followsPhone else {
        Self.withdrawPublishedIdentity()
        return
      }
      if CardPresence.shared.blocksPhone {
        Self.withdrawPublishedIdentity()
        return
      }
      let hasPairs = (try? RappDeviceVault().activePairIDs().isEmpty == false) ?? false
      guard hasPairs else {
        Self.withdrawPublishedIdentity()
        return
      }
      guard case .present(let named)? = holderCardStatus?.card else { return }
      if let published = Self.publishedCertificateDER(),
        RappCertificateFingerprint(certificate: published) != named
      {
        Self.withdrawPublishedIdentity()
        return
      }
      guard let der = certificateDER ?? Self.publishedCertificateDER(),
        RappCertificateFingerprint(certificate: der) == named
      else { return }
      let outcome = Self.publish(der)
      switch outcome {
      case .invalidCertificate(let window):
        rejectCertificate(named, window: window)
      case .published:
        fetchBackoff.reset()
      case .notPublished, .driverUnavailable:
        Self.withdrawPublishedIdentity()
        fetchBackoff.recordFailure(at: .now, driverUnavailable: outcome == .driverUnavailable)
        retryReadAfterFailure()
      case .readerHasPriority, .remoteUseOff:
        Self.withdrawPublishedIdentity()
      }
    }
  }
#endif

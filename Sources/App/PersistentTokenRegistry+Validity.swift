// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  extension PersistentTokenRegistry {
    private static let afterInclusiveEnd: TimeInterval = 0.001
    private static let wallClockRecheck: TimeInterval = 3_600

    /// Recheck wall time after waking, including for distant expiration dates.
    private static func waitForValidityChange(at date: Date) async {
      while !Task.isCancelled {
        let remaining = date.timeIntervalSinceNow
        guard remaining > 0 else { return }
        try? await Task.sleep(for: .seconds(min(remaining, wallClockRecheck)))
      }
    }

    /// Stop background reads of an ineligible leaf.
    ///
    /// A future validity window allows a fresh read on the same live session.
    internal func rejectCertificate(
      _ fingerprint: RappCertificateFingerprint, reconsiderAt start: Date?
    ) {
      Self.withdrawPublishedIdentity()
      identityOffer.rejectedLeaf = fingerprint
      fetchBackoff.reset()
      guard let start, let token = holderSessionToken else { return }
      validityTask = Task { @MainActor in
        await Self.waitForValidityChange(at: start)
        guard !Task.isCancelled, holderSessionToken == token,
          holderCardStatus?.card == .present(fingerprint),
          identityOffer.rejectedLeaf == fingerprint
        else { return }
        identityOffer.rejectedLeaf = nil
        readCertificate()
      }
    }

    /// The leaf can expire before either a card status or the grace deadline.
    internal func watchExpiry(of auth: CertBundle) {
      validityTask?.cancel()
      validityTask = Task { @MainActor in
        await Self.waitForValidityChange(
          at: auth.validity.upperBound.addingTimeInterval(Self.afterInclusiveEnd))
        guard !Task.isCancelled, certificateDER == auth.leafDER else { return }
        Self.withdrawPublishedIdentity()
        if case .present(let fingerprint)? = holderCardStatus?.card,
          RappCertificateFingerprint(certificate: auth.leafDER) == fingerprint
        {
          identityOffer.rejectedLeaf = fingerprint
        }
      }
    }
  }
#endif

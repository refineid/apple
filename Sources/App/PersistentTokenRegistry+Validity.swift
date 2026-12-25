// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine
  #if os(macOS)
    import AppKit
  #else
    import UIKit
  #endif

  extension PersistentTokenRegistry {
    private static let afterInclusiveEnd: TimeInterval = 0.001
    private static let wallClockRecheck: TimeInterval = 3_600

    /// The singleton receives clock corrections even during departure grace.
    internal func observeValidityChanges() {
      #if os(macOS)
        let active = NSApplication.didBecomeActiveNotification
      #else
        let active = UIApplication.didBecomeActiveNotification
      #endif
      for name in [active, Notification.Name.NSSystemClockDidChange] {
        let observer = NotificationCenter.default.addObserver(
          forName: name, object: nil, queue: .main
        ) {
          [weak self] _ in
          MainActor.assumeIsolated { self?.checkValidity() }
        }
        validityObservers.append(observer)
      }
    }

    /// Keep a time-based rejection eligible for clock correction.
    internal func rejectCertificate(
      _ fingerprint: RappCertificateFingerprint, window: ClosedRange<Date>?
    ) {
      Self.withdrawPublishedIdentity()
      identityOffer.rejectedLeaf = fingerprint
      fetchBackoff.reset()
      if let window { watchValidity(window) }
    }

    internal func stopWatchingValidity() {
      validityTask?.cancel()
      validityTask = nil
      validityWindow = nil
    }

    internal func watchValidity(_ window: ClosedRange<Date>) {
      validityWindow = window
      checkValidity()
    }

    /// Every wake rechecks wall time before acting on the current publication.
    private func checkValidity() {
      guard let window = validityWindow else { return }
      validityTask?.cancel()
      let now = Date()
      if let der = certificateDER, !window.contains(now) {
        let fingerprint = RappCertificateFingerprint(certificate: der)
        Self.withdrawPublishedIdentity()
        guard case .present(let named)? = holderCardStatus?.card, named == fingerprint else {
          return
        }
        identityOffer.rejectedLeaf = named
        validityWindow = window
      } else if certificateDER == nil, window.contains(now) {
        stopWatchingValidity()
        guard case .present(let named)? = holderCardStatus?.card,
          identityOffer.rejectedLeaf == named
        else { return }
        identityOffer.rejectedLeaf = nil
        readCertificate()
        return
      }
      guard now <= window.upperBound else { return }
      let next =
        now < window.lowerBound
        ? window.lowerBound : window.upperBound.addingTimeInterval(Self.afterInclusiveEnd)
      let delay = min(next.timeIntervalSince(now), Self.wallClockRecheck)
      validityTask = Task { @MainActor in
        try? await Task.sleep(for: .seconds(delay))
        guard !Task.isCancelled else { return }
        checkValidity()
      }
    }
  }
#endif

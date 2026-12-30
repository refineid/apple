// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Observation
import os

/// One uninterrupted registry binding visible to synchronous card workers.
@MainActor
@Observable
internal final class ReaderAttachment: Equatable {
  /// A suspended operation can never reacquire authority by looking up the
  /// same number again after refusal.
  internal struct Borrow: Sendable {
    internal let attachment: ReaderAttachment
    internal let lease: AccessLease

    @MainActor
    fileprivate init(_ owner: ReaderAttachment) {
      attachment = owner
      lease = owner.accessLease
    }
  }

  /// Commands already on a background queue must also stop on refusal.
  internal final class AccessLease: Sendable {
    private let revoked = OSAllocatedUnfairLock(initialState: false)

    internal var isCurrent: Bool { !revoked.withLock { $0 } }

    fileprivate func revoke() {
      revoked.withLock { $0 = true }
    }
  }

  internal let slotName: String
  internal let document: DocumentID
  private let retired = OSAllocatedUnfairLock(initialState: false)

  nonisolated internal var isCurrent: Bool { !retired.withLock { $0 } }

  /// The only retained CAN for travel reads on this insertion.
  internal var accessNumber: CardAccessNumber? { suspended ? nil : verified }

  @ObservationIgnored internal private(set) var accessLease = AccessLease()
  internal var borrow: Borrow { Borrow(self) }
  private var verified: CardAccessNumber?
  private var cached: (capture: TravelDocumentReader.Capture, certificate: Data?)?
  private var suspended = false
  private var resetting = false

  internal init(_ insertion: LocalInsertion) {
    slotName = insertion.slotName
    document = insertion.documentID
  }

  nonisolated internal static func == (lhs: ReaderAttachment, rhs: ReaderAttachment) -> Bool {
    lhs === rhs
  }

  internal static func reconcile(
    _ attachments: inout [DocumentID: ReaderAttachment],
    next: [String: LocalInsertion],
    suspended: Set<DocumentID>
  ) {
    for (identifier, attachment) in attachments {
      if next[attachment.slotName]?.documentID == identifier {
        attachment.resume()
      } else if !suspended.contains(identifier) || !attachment.suspendForReset() {
        attachments.removeValue(forKey: identifier)?.retire()
      }
    }
  }

  internal func remember(_ number: CardAccessNumber) {
    guard isCurrent, !suspended else { return }
    if verified?.refusalFingerprint != number.refusalFingerprint {
      accessLease.revoke()
      accessLease = AccessLease()
      cached = nil
    }
    verified = number
  }

  /// Keep one complete capture and the leaf checked in its secure session.
  ///
  /// The request and its permission would retain the attachment itself.
  internal func remember(
    _ request: TravelDocumentReader.Request, capture: TravelDocumentReader.Capture
  ) {
    guard isCurrent, !suspended else { return }
    remember(request.access)
    if cached?.capture.document.sodBytes != capture.document.sodBytes {
      cached = nil
    }
    // A remote request cannot create or replace a local biometric presentation.
    guard !request.isDisclosure, capture.terminal.total > 0,
      capture.terminal.accepted == capture.terminal.total,
      capture.document.hasVerifiedImages
    else { return }
    cached = (capture, request.expectedCertificate)
  }

  internal func cachedCapture(expectedCertificate: Data?) -> TravelDocumentReader.Capture? {
    guard accessNumber != nil, !resetting, let cached else { return nil }
    if let expectedCertificate {
      guard !expectedCertificate.isEmpty, cached.certificate == expectedCertificate else {
        return nil
      }
    }
    return cached.capture
  }

  internal func refused(_ number: CardAccessNumber) {
    guard verified?.refusalFingerprint == number.refusalFingerprint else { return }
    accessLease.revoke()
    verified = nil
    cached = nil
  }

  /// Only a programmatic reset with the original valid handle can bridge a
  /// temporary vacancy.
  ///
  /// No new operation can borrow the CAN during the gap.
  internal func beginReset() -> Bool {
    guard isCurrent, !resetting else { return false }
    resetting = true
    return true
  }

  internal func suspendForReset() -> Bool {
    guard resetting, isCurrent else { return false }
    suspended = true
    return true
  }

  internal func resume() {
    if suspended { suspended = false }
  }

  /// Check the original handle before exposing the session result or retiring the insertion.
  internal func endReset(reconcile: () -> Bool) {
    let confirmed = reconcile()
    resetting = false
    if suspended || !confirmed { retire() }
  }

  internal func retire() {
    retired.withLock { $0 = true }
    accessLease.revoke()
    verified = nil
    cached = nil
  }
}

extension TravelDocumentData {
  /// Only images present in this same verified inventory can be reused.
  internal var hasVerifiedImages: Bool {
    guard parsedMrz != nil, sodBytes?.isEmpty == false,
      let integrity = sodIntegrity, integrity.allMatched,
      dataGroups.contains(.dg1), integrity.matchedGroups.contains(.dg1)
    else { return false }
    return TravelDocumentMedia.Item.allCases.allSatisfy { item in
      let listed = dataGroups.contains(item.group)
      return listed == integrity.matchedGroups.contains(item.group)
        && listed == (item.image(in: self) != nil)
    }
  }
}

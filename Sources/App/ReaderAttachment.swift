// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Observation
import os

/// One uninterrupted registry binding visible to synchronous card workers.
@MainActor
@Observable
internal final class ReaderAttachment: Equatable {
  internal let slotName: String
  internal let document: DocumentID
  private let retired = OSAllocatedUnfairLock(initialState: false)

  nonisolated internal var isCurrent: Bool { !retired.withLock { $0 } }

  /// The only retained CAN for travel reads on this insertion.
  internal var accessNumber: CardAccessNumber? { suspended ? nil : verified }

  private var verified: CardAccessNumber?
  private var suspended = false
  @ObservationIgnored private var resetting = false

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
    verified = number
  }

  internal func refused(_ number: CardAccessNumber) {
    guard verified?.refusalFingerprint == number.refusalFingerprint else { return }
    verified = nil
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

  internal func endReset() {
    resetting = false
    if suspended { retire() }
  }

  internal func retire() {
    retired.withLock { $0 = true }
    verified = nil
  }
}

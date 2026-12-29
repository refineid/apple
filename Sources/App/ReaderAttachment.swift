// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import os

/// One uninterrupted registry binding visible to synchronous card workers.
internal final class ReaderAttachment: Equatable, Sendable {
  internal let slotName: String
  internal let document: DocumentID
  private let retired = OSAllocatedUnfairLock(initialState: false)

  internal var isCurrent: Bool { !retired.withLock { $0 } }

  internal init(_ insertion: LocalInsertion) {
    slotName = insertion.slotName
    document = insertion.documentID
  }

  internal static func == (lhs: ReaderAttachment, rhs: ReaderAttachment) -> Bool {
    lhs === rhs
  }

  internal func retire() {
    retired.withLock { $0 = true }
  }
}

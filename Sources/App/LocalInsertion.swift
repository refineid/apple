// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// One attachment lifetime, independent of token ID, holder and printed serial.
internal struct LocalInsertion: Equatable, Sendable {
  internal let readerID = LocalReaderID()
  internal let documentID = DocumentID()
  internal let observation: ReaderSlotObservation

  internal var slotName: String { observation.name }
}

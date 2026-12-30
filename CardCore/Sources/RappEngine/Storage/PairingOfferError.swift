// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Structural or policy failure in a bootstrap answer: a `pairing-offer` or
/// a `pairing-busy`.
internal enum PairingOfferError: Error, Equatable {
  case deadlineOverflow
  case emptyRequiredArray
  case invalidLifetime
  case invalidTransport
  case mandatorySuiteMissing
  case missingField(String)
  case oversized
  /// A `pairing-busy` wait outside the schema's range.
  case retryAfterOutOfRange(UInt64)
  case tooManyTransports
  /// The offer does not list the transport it was received over.
  case transportNotOffered
  case unknownField
  case unsupportedVersion
  case wire(WireError)
  case wrongLength(String)
  case wrongScheme
  case wrongType
}

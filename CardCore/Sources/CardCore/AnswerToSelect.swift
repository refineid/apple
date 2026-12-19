// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Validated Answer-To-Select bytes from a contactless (ISO/IEC 14443-4)
/// session, enforcing non-empty input, the 254-byte cap, and that the leading
/// `TL` length octet equals the total byte count.
public struct AnswerToSelect: Equatable, Hashable, Sendable {
  /// Validated ATS bytes (`TL || T0 || ...`).
  public let bytes: Data

  /// Wraps `bytes` as an ISO/IEC 14443-4 ATS, returning nil when empty,
  /// longer than 254 bytes, or when `TL` disagrees with `bytes.count`.
  public init?(bytes: Data) {
    guard
      let lengthByte = bytes.first,
      bytes.count <= FineidCardTypeValues.atsMaximumLength,
      Int(lengthByte) == bytes.count
    else {
      return nil
    }
    self.bytes = bytes
  }
}

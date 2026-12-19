// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Outcome of a to-EOF binary read that confirms end-of-file with an explicit
/// follow-up probe whenever a card returns a short `9000` chunk.
///
/// Mirrors `refineid-pkcs15`'s `read_binary_confirmed`: a card that imposes an
/// internal maximum `READ BINARY` length smaller than the host's chunk size
/// returns a short `9000` chunk mid-file. Probing the next offset catches that
/// extra data and reports ``FileEnd/incomplete`` instead of silently treating
/// the short chunk as EOF.
public struct ConfirmedBinaryRead: Equatable, Sendable {
  /// Whether end-of-file was confirmed by the card.
  public enum FileEnd: Equatable, Sendable {
    /// End-of-file was explicitly confirmed (`6282`, `6B00`, or empty next read).
    case confirmed

    /// The follow-up probe at the next offset returned data or stopped at the
    /// read cap, so additional bytes exist beyond ``bytes``.
    case incomplete
  }

  /// Bytes read from the selected elementary file.
  public let bytes: Data

  /// Whether end-of-file was confirmed.
  public let end: FileEnd

  /// Creates one confirmed-read outcome.
  public init(bytes: Data, end: FileEnd) {
    self.bytes = bytes
    self.end = end
  }
}

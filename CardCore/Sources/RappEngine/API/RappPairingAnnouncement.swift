// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A pairing TXT record can identify a candidate or suggest a software update.
public enum RappPairingAnnouncement: Equatable, Sendable {
  /// Only this version can enter the pairing search.
  case compatible
  /// An incompatible announcement is a hint only.
  case versionMismatch

  private static let mode = "pairing"
  private static let versionIndex = 0
  private static let modeIndex = 1

  /// The exact pairing record published by this implementation.
  public static let entries = [
    RappTxtEntry(key: AnnouncementText.versionKey, value: AnnouncementText.version),
    RappTxtEntry(key: AnnouncementText.modeKey, value: mode),
  ]

  /// Rejects malformed records and other discovery modes.
  public init?(txt: [RappTxtEntry]) {
    guard
      let values = try? AnnouncementText.values(
        txt.map { ($0.key, $0.value) },
        keys: [AnnouncementText.versionKey, AnnouncementText.modeKey]),
      values[Self.modeIndex] == Self.mode,
      let version = values[Self.versionIndex]
    else { return nil }
    if version == AnnouncementText.version {
      self = .compatible
    } else if version == "1" || version.wholeMatch(of: /[0-9]{2}\.[0-9]{2}\.[0-9]{2}/) != nil {
      self = .versionMismatch
    } else {
      return nil
    }
  }
}

// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Stable, collision-resistant names shared by every signing surface.
internal enum SignedDocumentName {
  /// What a long-term signature's name carries after the suffix:
  /// nothing.
  internal static let longTermMarker = ""

  /// Separator written before the localized signed word.
  private static let suffixLead = " - "

  /// Known translations of `output.signed` across shipped locales, so
  /// re-signing a file originally signed in another language replaces
  /// its suffix instead of chaining another one onto it.
  private static let shippedSignedWords: [String] = [
    "signed",
    "allekirjoitettu",
    "undertecknad",
    "allkirjastatud",
  ]

  /// Optional development-build level markers that may trail a signed
  /// timestamp suffix.
  private static let developmentMarkers: [String] = [
    "-dev-B-LT",
    "-dev-B-T",
    "-dev-B-B",
  ]

  /// Character and UTF-8 byte count of `YYYY-MM-DDTHH-MM-SSZ`.
  private static let instantLength = 20

  /// Zero-based UTF-8 indices of the fixed punctuation in `YYYY-MM-DDTHH-MM-SSZ`.
  private static let dateDashOne = 4
  private static let dateDashTwo = 7
  private static let dateTimeSeparator = 10
  private static let timeDashOne = 13
  private static let timeDashTwo = 16
  private static let utcMarker = 19

  /// The localized word written before the UTC timestamp.
  nonisolated private static var localizedSignedWord: String {
    String(
      localized: "output.signed",
      defaultValue: "signed",
      table: "DocumentSigning")
  }

  /// The name a signed output is offered under. `marker` follows the
  /// suffix: empty for a long-term signature, the level for a
  /// development one.
  nonisolated internal static func suggested(
    sourceNames: [String],
    format: SignatureFormat,
    at instant: Date,
    marker: String
  ) -> String {
    let stem: String
    if sourceNames.count == 1, let name = sourceNames.first {
      let rawStem = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
      stem = Self.baseStem(from: rawStem)
    } else {
      stem = String(
        localized: "output.multiple",
        defaultValue: "portfolio",
        table: "DocumentSigning")
    }
    let pathExtension = format == .pades ? "pdf" : "asice"
    return stem + Self.suffix(at: instant) + marker + "." + pathExtension
  }

  /// Strips one or more trailing signed-timestamp suffixes (and any
  /// trailing development level marker) from `stem` so re-signing a
  /// previously signed document replaces the earlier timestamp rather
  /// than chaining suffixes.
  ///
  /// Never strips down to an empty stem.
  nonisolated internal static func baseStem(from stem: String) -> String {
    var current = stem
    while let stripped = Self.removingOneTrailingSuffix(from: current),
      !stripped.trimmingCharacters(in: .whitespaces).isEmpty
    {
      current = stripped
    }
    return current
  }

  /// The suffix every signed output's name carries: the word for
  /// signing in the app's language, then the UTC instant with colons
  /// replaced.
  ///
  /// The instant stays in the engineering form in every language and
  /// only the word is translated.
  nonisolated internal static func suffix(at instant: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.formatOptions = [.withInternetDateTime]
    let instantText = formatter.string(from: instant)
      .replacingOccurrences(of: ":", with: "-")
      .replacingOccurrences(of: "+00-00", with: "Z")
    return "\(Self.suffixLead)\(Self.localizedSignedWord) \(instantText)"
  }

  /// Removes a single trailing `" - <word> <YYYY-MM-DDTHH-MM-SSZ>[<dev-marker>]"`
  /// from `stem`, or returns nil when `stem` does not end with one.
  nonisolated private static func removingOneTrailingSuffix(from stem: String) -> String? {
    var candidate = stem
    for marker in Self.developmentMarkers where candidate.hasSuffix(marker) {
      candidate.removeLast(marker.count)
      break
    }
    guard candidate.count > Self.instantLength else { return nil }
    let instantStart = candidate.index(candidate.endIndex, offsetBy: -Self.instantLength)
    let instantPart = candidate[instantStart...]
    guard Self.isSignedTimestamp(instantPart) else { return nil }
    let beforeInstant = candidate[..<instantStart]
    var words = Self.shippedSignedWords
    let currentWord = Self.localizedSignedWord
    if !words.contains(currentWord) {
      words.append(currentWord)
    }
    for word in words {
      let tag = "\(Self.suffixLead)\(word) "
      if beforeInstant.hasSuffix(tag) {
        return String(beforeInstant.dropLast(tag.count))
      }
    }
    return nil
  }

  /// Whether `text` matches `YYYY-MM-DDTHH-MM-SSZ` and names a valid UTC instant.
  nonisolated private static func isSignedTimestamp(_ text: Substring) -> Bool {
    var bytes = Array(text.utf8)
    guard bytes.count == Self.instantLength,
      bytes.indices.allSatisfy({ Self.matchesTimestampSlot(bytes[$0], at: $0) })
    else {
      return false
    }
    let colon = UInt8(ascii: ":")
    bytes[Self.timeDashOne] = colon
    bytes[Self.timeDashTwo] = colon
    guard let isoString = String(bytes: bytes, encoding: .utf8) else { return false }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: isoString) != nil
  }

  /// Whether `byte` fits position `index` of `YYYY-MM-DDTHH-MM-SSZ`.
  nonisolated private static func matchesTimestampSlot(_ byte: UInt8, at index: Int) -> Bool {
    switch index {
    case Self.dateDashOne, Self.dateDashTwo, Self.timeDashOne, Self.timeDashTwo:
      byte == UInt8(ascii: "-")

    case Self.dateTimeSeparator:
      byte == UInt8(ascii: "T")

    case Self.utcMarker:
      byte == UInt8(ascii: "Z")

    default:
      byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }
  }
}

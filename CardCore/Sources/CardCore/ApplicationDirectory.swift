// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Parsed ISO/IEC 7816-4 `EF.DIR` (`3F00/2F00`) application directory.
///
/// Mirrors `refineid-pkcs15` `ApplicationDirectory`: validates confirmed EOF
/// reads, skips zero and all-ones padding octets between `61h` application
/// templates, and exposes deterministic label lookup for `"Organisaatiokortti"`
/// and `"Estonian eID"`.
public struct ApplicationDirectory: Equatable, Sendable {
  /// One parsed `61h` application template from `EF.DIR`.
  public struct Entry: Equatable, Sendable {
    /// Application identifier (`4Fh`), validated to ISO/IEC 7816-5 bounds.
    public let identifier: ApplicationIdentifier

    /// Non-empty UTF-8 display label (`50h`), when published.
    public let label: String?
  }

  /// Outcome of looking up an application label in `EF.DIR`.
  public enum Lookup: Equatable, Sendable {
    /// No entry carries the requested label.
    case absent

    /// More than one entry carries the requested label.
    case ambiguous

    /// Exactly one entry carries the requested label and names this AID.
    case identified(ApplicationIdentifier)
  }

  /// Application label published in `EF.DIR` by EstEID 2025 cards.
  public static let estonianEidLabel = "Estonian eID"

  /// Application label published in `EF.DIR` by FINEID organizational cards.
  public static let organizationCardLabel = "Organisaatiokortti"

  private static let fileIdentifierByteCount = 2

  /// Every parsed application template in file order.
  public let entries: [Entry]

  /// Whether `EF.DIR` unambiguously announces a FINEID organizational card.
  public var indicatesOrganizationCard: Bool {
    if case .identified = identifier(labelled: Self.organizationCardLabel) {
      return true
    }
    return false
  }

  /// Validates a confirmed `EF.DIR` read; returns nil if incomplete or malformed.
  public init?(confirmedRead: ConfirmedBinaryRead) {
    guard confirmedRead.end == .confirmed else { return nil }
    self.init(bytes: confirmedRead.bytes)
  }

  /// Parses raw `EF.DIR` octets as `61h` application templates, skipping
  /// padding octets between or after templates.
  public init?(bytes: Data) {
    guard let parsed = try? Self.parseEntries(in: bytes) else {
      return nil
    }
    self.entries = parsed
  }

  private static func parseEntries(in bytes: Data) throws -> [Entry] {
    let raw = Array(bytes)
    var index = 0
    var result: [Entry] = []
    while index < raw.count {
      let byte = raw[index]
      if byte == FineidValues.directoryPaddingZero || byte == FineidValues.directoryPaddingOnes {
        index += 1
        continue
      }
      let (record, nextIndex) = try DerTlvRecord.record(in: raw, at: index)
      guard record.tag == FineidValues.applicationTemplateTag else {
        throw DerTlvRecord.Malformed()
      }
      result.append(try parseTemplate(record.value))
      index = nextIndex
    }
    return result
  }

  private static func parseTemplate(_ content: Data) throws -> Entry {
    let records = try DerTlvRecord.sequence(in: content)
    var identifier: ApplicationIdentifier?
    var label: String?
    var sawLabel = false
    var sawPath = false
    for record in records {
      switch record.tag {
      case FineidValues.applicationIdentifierTag:
        identifier = try parseUniqueIdentifier(record.value, existing: identifier)

      case FineidValues.applicationLabelTag:
        guard !sawLabel else { throw DerTlvRecord.Malformed() }
        sawLabel = true
        label = try parseLabel(record.value)

      case FineidValues.applicationPathTag:
        guard !sawPath, record.value.count.isMultiple(of: Self.fileIdentifierByteCount) else {
          throw DerTlvRecord.Malformed()
        }
        sawPath = true

      default:
        continue
      }
    }
    guard let resolvedIdentifier = identifier else {
      throw DerTlvRecord.Malformed()
    }
    return Entry(identifier: resolvedIdentifier, label: label)
  }

  private static func parseUniqueIdentifier(
    _ value: Data,
    existing: ApplicationIdentifier?
  ) throws -> ApplicationIdentifier {
    guard existing == nil, let parsed = ApplicationIdentifier(data: value) else {
      throw DerTlvRecord.Malformed()
    }
    return parsed
  }

  private static func parseLabel(_ value: Data) throws -> String? {
    guard !value.isEmpty else { return nil }
    guard let text = String(data: value, encoding: .utf8) else {
      throw DerTlvRecord.Malformed()
    }
    return text
  }

  /// Looks up the single AID published under `label`.
  public func identifier(labelled label: String) -> Lookup {
    guard !label.isEmpty else { return .absent }
    let matches = entries.filter { entry in entry.label == label }
    guard let first = matches.first else { return .absent }
    guard matches.count == 1 else { return .ambiguous }
    return .identified(first.identifier)
  }
}

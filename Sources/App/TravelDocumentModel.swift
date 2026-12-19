// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Volatile in-memory state driving the Travel Document (`eMRTD`) screen.
///
/// Holds parsed MRZ fields, portrait/signature images, and chip authenticity
/// outcomes strictly in memory and clears every field on ``clearAll()``.
/// Nothing held here is persisted to disk, Keychain, or UserDefaults.
@MainActor
internal final class TravelDocumentModel: ObservableObject {
  /// Maximum ASCII characters in an ICAO Doc 9303 MRZ document number.
  internal static let maximumDocumentNumberLength = 9

  /// Exact ASCII digit count for `YYMMDD` MRZ date fields.
  internal static let mrzDateLength = 6

  /// Selected PACE access mode (6-digit CAN or MRZ fields).
  @Published internal var accessMode: TravelDocumentAccessMode = .can

  /// Entered 6-digit Card Access Number (volatile).
  @Published internal var cardAccessNumber = ""

  /// Entered MRZ document number (volatile, up to 9 characters).
  @Published internal var documentNumber = ""

  /// Entered MRZ date of birth in `YYMMDD` form (volatile).
  @Published internal var dateOfBirth = ""

  /// Entered MRZ date of expiry in `YYMMDD` form (volatile).
  @Published internal var dateOfExpiry = ""

  /// Whether a card/NFC read is currently running.
  @Published internal private(set) var isReading = false

  /// Most recently read travel document, cleared when the window closes.
  @Published internal private(set) var document: TravelDocumentData?

  /// Optional classified chip model name derived from the slot ATR.
  @Published internal private(set) var documentModelName: String?

  /// Localized error message from the last failed read, if any.
  @Published internal private(set) var failureMessage: String?

  /// True when the entered CAN or MRZ fields validate and no read is active.
  internal var canRead: Bool {
    !isReading && validatedAccessKey() != nil
  }

  /// Sanitizes user input for an MRZ document number (uppercase ASCII `A-Z`,
  /// `0-9`, `<`, capped at 9 characters).
  internal static func filterDocumentNumber(_ raw: String) -> String {
    let filtered = raw.uppercased().filter { character in
      guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else {
        return false
      }
      return (scalar >= "A" && scalar <= "Z")
        || (scalar >= "0" && scalar <= "9")
        || scalar == "<"
    }
    return String(filtered.prefix(Self.maximumDocumentNumberLength))
  }

  /// Sanitizes user input for a six-digit `YYMMDD` MRZ date field.
  internal static func filterDateDigits(_ raw: String) -> String {
    let digits = raw.filter { $0.isASCII && $0.isNumber }
    return String(digits.prefix(Self.mrzDateLength))
  }

  /// Starts reading the travel document over the active card reader or NFC antenna.
  internal func read() {
    guard !isReading, let accessKey = validatedAccessKey() else { return }
    isReading = true
    failureMessage = nil

    Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await TravelDocumentReader.read(accessKey: accessKey)
        document = result.document
        documentModelName = result.modelName
        failureMessage = nil
      } catch {
        document = nil
        documentModelName = nil
        failureMessage = error.localizedDescription
      }
      isReading = false
    }
  }

  /// Clears all travel-document data and entered access credentials from memory.
  internal func clearAll() {
    cardAccessNumber = ""
    documentNumber = ""
    dateOfBirth = ""
    dateOfExpiry = ""
    document = nil
    documentModelName = nil
    failureMessage = nil
    isReading = false
  }

  /// Clears only the displayed document and error while keeping entered fields.
  internal func clearResult() {
    document = nil
    documentModelName = nil
    failureMessage = nil
  }

  private func validatedAccessKey() -> TravelDocumentReader.AccessKey? {
    switch accessMode {
    case .can:
      guard let can = CardAccessNumber(digits: cardAccessNumber) else { return nil }
      return .can(can)

    case .mrz:
      guard
        let mrz = MrzAccessKey(
          documentNumber: documentNumber,
          dateOfBirth: dateOfBirth,
          dateOfExpiry: dateOfExpiry
        )
      else {
        return nil
      }
      return .mrz(mrz)
    }
  }
}

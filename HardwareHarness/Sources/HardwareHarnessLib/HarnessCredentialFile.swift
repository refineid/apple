// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Loads owner-provided credential files without logging values or lengths,
/// and derives reversible alternate PIN values for self-restoring rotation tests.
public enum HarnessCredentialFile {
  private static let asciiZero: UInt8 = 48
  private static let asciiNine: UInt8 = 57
  private static let decimalRadix: UInt8 = 10

  /// Reads one ASCII credential string from `path`, trimming surrounding
  /// whitespace and newlines.
  ///
  /// Never interpolates file contents or length into thrown errors.
  public static func readTrimmedDigits(fromPath path: String, role: String) throws -> String {
    let url = URL(fileURLWithPath: path)
    let raw: String
    do {
      raw = try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw HarnessError.invalidCredentialFile(role: role)
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, isAllAsciiDigits(trimmed) else {
      throw HarnessError.invalidCredentialFile(role: role)
    }
    return trimmed
  }

  /// Derives a distinct valid temporary PIN of the exact same digit count by
  /// incrementing the final ASCII digit modulo 10.
  ///
  /// Used by self-restoring PIN change tests (`original -> temporary -> original`)
  /// so cards that refuse changing a PIN to its current value still exercise
  /// `CHANGE REFERENCE DATA` cleanly without ever printing either PIN.
  public static func deriveAlternatePin(from original: String) -> String? {
    var bytes = Array(original.utf8)
    guard !bytes.isEmpty, isAllAsciiDigits(original) else {
      return nil
    }
    let lastIndex = bytes.count - 1
    let digitValue = bytes[lastIndex] - Self.asciiZero
    let shifted = (digitValue + 1) % Self.decimalRadix
    bytes[lastIndex] = Self.asciiZero + shifted
    return String(bytes: bytes, encoding: .utf8)
  }

  /// Loads a validated ``CardAccessNumber`` from `path`.
  public static func loadCardAccessNumber(fromPath path: String) throws -> CardAccessNumber {
    let digits = try readTrimmedDigits(fromPath: path, role: "CAN")
    guard let accessNumber = CardAccessNumber(digits: digits) else {
      throw HarnessError.invalidCredentialFile(role: "CAN")
    }
    return accessNumber
  }

  /// Loads a validated ``Pin1Entry`` from `path`.
  public static func loadPin1Entry(fromPath path: String) throws -> Pin1Entry {
    let digits = try readTrimmedDigits(fromPath: path, role: "PIN1")
    guard let entry = Pin1Entry(digits: digits) else {
      throw HarnessError.invalidCredentialFile(role: "PIN1")
    }
    return entry
  }

  /// Loads a validated ``Pin2Entry`` from `path`.
  public static func loadPin2Entry(fromPath path: String) throws -> Pin2Entry {
    let digits = try readTrimmedDigits(fromPath: path, role: "PIN2")
    guard let entry = Pin2Entry(digits: digits) else {
      throw HarnessError.invalidCredentialFile(role: "PIN2")
    }
    return entry
  }

  /// Loads a validated one-shot ``Puk`` from `path`.
  public static func loadPuk(fromPath path: String) throws -> Puk {
    let digits = try readTrimmedDigits(fromPath: path, role: "PUK")
    guard let puk = Puk(digits: digits) else {
      throw HarnessError.invalidCredentialFile(role: "PUK")
    }
    return puk
  }

  /// Loads an alternate ``Pin1Entry`` distinct from the digits stored at `path`.
  public static func loadAlternatePin1Entry(fromPath path: String) throws -> Pin1Entry {
    let original = try readTrimmedDigits(fromPath: path, role: "PIN1")
    guard
      let alternate = deriveAlternatePin(from: original),
      let entry = Pin1Entry(digits: alternate)
    else {
      throw HarnessError.invalidCredentialFile(role: "PIN1")
    }
    return entry
  }

  /// Loads an alternate ``Pin2Entry`` distinct from the digits stored at `path`.
  public static func loadAlternatePin2Entry(fromPath path: String) throws -> Pin2Entry {
    let original = try readTrimmedDigits(fromPath: path, role: "PIN2")
    guard
      let alternate = deriveAlternatePin(from: original),
      let entry = Pin2Entry(digits: alternate)
    else {
      throw HarnessError.invalidCredentialFile(role: "PIN2")
    }
    return entry
  }

  private static func isAllAsciiDigits(_ text: String) -> Bool {
    text.utf8.allSatisfy { byte in
      byte >= Self.asciiZero && byte <= Self.asciiNine
    }
  }
}

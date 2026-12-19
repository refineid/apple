// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// File paths pointing to owner-provided credential files for a harness run.
///
/// Paths are resolved on demand and values are loaded straight into CardCore
/// zeroizing credential types without ever storing raw digits in this struct.
public struct HarnessCredentialSet: Equatable, Sendable {
  /// Optional path to a file containing the six-digit CAN.
  public let canPath: String?

  /// Optional path to a file containing PIN 1.
  public let pin1Path: String?

  /// Optional path to a file containing PIN 2.
  public let pin2Path: String?

  /// Optional path to a file containing the PUK.
  public let pukPath: String?

  /// Creates a credential file set from explicit paths.
  public init(
    canPath: String? = nil,
    pin1Path: String? = nil,
    pin2Path: String? = nil,
    pukPath: String? = nil
  ) {
    self.canPath = canPath
    self.pin1Path = pin1Path
    self.pin2Path = pin2Path
    self.pukPath = pukPath
  }

  /// Builds standard file paths `<directory>/<prefix>-{can,pin1,pin2,puk}.txt`
  /// for `profile`, allowing explicit flag overrides to take precedence.
  public static func resolved(
    for profile: HarnessCardProfile,
    directory: String?,
    overrides: Self
  ) -> Self {
    guard let directory else { return overrides }
    let prefix = profile.defaultCredentialPrefix
    let base = URL(fileURLWithPath: directory)
    let defaultCan: String? =
      profile.usesCardAccessNumber
      ? base.appendingPathComponent("\(prefix)-can.txt").path
      : nil
    let defaultPin1 = base.appendingPathComponent("\(prefix)-pin1.txt").path
    let defaultPin2 = base.appendingPathComponent("\(prefix)-pin2.txt").path
    let defaultPuk = base.appendingPathComponent("\(prefix)-puk.txt").path
    return Self(
      canPath: overrides.canPath ?? defaultCan,
      pin1Path: overrides.pin1Path ?? defaultPin1,
      pin2Path: overrides.pin2Path ?? defaultPin2,
      pukPath: overrides.pukPath ?? defaultPuk
    )
  }

  /// Loads the required CAN or throws ``HarnessError/missingCredential(role:)``.
  public func requireCardAccessNumber() throws -> CardAccessNumber {
    guard let canPath else {
      throw HarnessError.missingCredential(role: "CAN")
    }
    return try HarnessCredentialFile.loadCardAccessNumber(fromPath: canPath)
  }

  /// Loads the required PIN 1 entry or throws ``HarnessError/missingCredential(role:)``.
  public func requirePin1Entry() throws -> Pin1Entry {
    guard let pin1Path else {
      throw HarnessError.missingCredential(role: "PIN1")
    }
    return try HarnessCredentialFile.loadPin1Entry(fromPath: pin1Path)
  }

  /// Loads the required PIN 2 entry or throws ``HarnessError/missingCredential(role:)``.
  public func requirePin2Entry() throws -> Pin2Entry {
    guard let pin2Path else {
      throw HarnessError.missingCredential(role: "PIN2")
    }
    return try HarnessCredentialFile.loadPin2Entry(fromPath: pin2Path)
  }

  /// Loads an alternate PIN 1 entry for self-restoring change verification.
  public func requireAlternatePin1Entry() throws -> Pin1Entry {
    guard let pin1Path else {
      throw HarnessError.missingCredential(role: "PIN1")
    }
    return try HarnessCredentialFile.loadAlternatePin1Entry(fromPath: pin1Path)
  }

  /// Loads an alternate PIN 2 entry for self-restoring change verification.
  public func requireAlternatePin2Entry() throws -> Pin2Entry {
    guard let pin2Path else {
      throw HarnessError.missingCredential(role: "PIN2")
    }
    return try HarnessCredentialFile.loadAlternatePin2Entry(fromPath: pin2Path)
  }

  /// Loads the required one-shot PUK or throws ``HarnessError/missingCredential(role:)``.
  public func requirePuk() throws -> Puk {
    guard let pukPath else {
      throw HarnessError.missingCredential(role: "PUK")
    }
    return try HarnessCredentialFile.loadPuk(fromPath: pukPath)
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// Constant-time `EF.SOD` data-group hash verification (ICAO Doc 9303 Part 10).
///
/// Confirms that each data group read from the chip hashes to the digest
/// recorded inside `LDSSecurityObject.dataGroupHashValues`. This verifies
/// internal consistency between the read files and `EF.SOD`; it does not
/// verify the issuing country's CSCA certificate chain.
public struct TravelDocumentIntegrity: Equatable, Sendable {
  /// Digest algorithm declared by `LDSSecurityObject`.
  public let algorithm: SecurityObjectFile.DigestAlgorithm

  /// Data groups whose computed digest matched `EF.SOD`, sorted ascending.
  public let matchedGroups: [DataGroupNumber]

  /// Data groups whose computed digest differed from `EF.SOD`, sorted ascending.
  public let mismatchedGroups: [DataGroupNumber]

  /// True when at least one read data group matched and none mismatched.
  public var allMatched: Bool {
    !matchedGroups.isEmpty && mismatchedGroups.isEmpty
  }

  /// Creates an integrity summary directly.
  public init(
    algorithm: SecurityObjectFile.DigestAlgorithm,
    matchedGroups: [DataGroupNumber],
    mismatchedGroups: [DataGroupNumber]
  ) {
    self.algorithm = algorithm
    self.matchedGroups = matchedGroups.sorted()
    self.mismatchedGroups = mismatchedGroups.sorted()
  }

  /// Verifies every read data group against `securityObject` in constant time.
  ///
  /// Hashes each `(number, rawBytes)` file under the digest algorithm declared
  /// by `securityObject` and compares it against `dataGroupHashes`.
  public static func verify(
    securityObject: SecurityObjectFile,
    dataGroups: [(DataGroupNumber, Data)]
  ) -> Self {
    let expectedByGroup = Dictionary(
      uniqueKeysWithValues: securityObject.dataGroupHashes.map { ($0.number, $0.hash) }
    )
    var matched: [DataGroupNumber] = []
    var mismatched: [DataGroupNumber] = []

    for (number, rawBytes) in dataGroups {
      guard let expected = expectedByGroup[number] else { continue }
      let computed = Self.digest(rawBytes, algorithm: securityObject.hashAlgorithm)
      if Self.constantTimeEqual(computed, expected) {
        matched.append(number)
      } else {
        mismatched.append(number)
      }
    }

    return Self(
      algorithm: securityObject.hashAlgorithm,
      matchedGroups: matched,
      mismatchedGroups: mismatched
    )
  }

  private static func digest(
    _ data: Data,
    algorithm: SecurityObjectFile.DigestAlgorithm
  ) -> Data {
    switch algorithm {
    case .sha256:
      Data(SHA256.hash(data: data))

    case .sha384:
      Data(SHA384.hash(data: data))

    case .sha512:
      Data(SHA512.hash(data: data))
    }
  }

  private static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
    guard lhs.count == rhs.count else { return false }
    var diff: UInt8 = 0
    for (leftByte, rightByte) in zip(lhs, rhs) {
      diff |= leftByte ^ rightByte
    }
    return diff == 0
  }
}

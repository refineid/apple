// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// PACE mechanisms in EF.CardAccess (ICAO Doc 9303 Part 11 section 9.2).
internal enum CardAccessValues {
  /// How the card derives the mapped generator, the first arc below
  /// id-PACE (ICAO 9303-11 section 9.2.3).
  internal enum Mapping: UInt, Sendable {
    /// `id-PACE-DH-GM(1)`: finite-field DH, generic mapping.
    case diffieHellmanGeneric = 0x01

    /// `id-PACE-ECDH-GM(2)`: elliptic-curve DH, generic mapping.
    case ellipticGeneric = 0x02

    /// `id-PACE-DH-IM(3)`: finite-field DH, integrated mapping.
    case diffieHellmanIntegrated = 0x03

    /// `id-PACE-ECDH-IM(4)`: elliptic-curve DH, integrated mapping.
    case ellipticIntegrated = 0x04

    /// `id-PACE-ECDH-CAM(6)`: elliptic-curve DH, chip-authentication
    /// mapping.
    case ellipticChipAuthentication = 0x06

    /// What this mapping is called in the specification.
    internal var name: String {
      switch self {
      case .diffieHellmanGeneric:
        "DH-GM"

      case .ellipticGeneric:
        "ECDH-GM"

      case .diffieHellmanIntegrated:
        "DH-IM"

      case .ellipticIntegrated:
        "ECDH-IM"

      case .ellipticChipAuthentication:
        "ECDH-CAM"
      }
    }

    /// Whether the identifier names integrated mapping.
    internal var isIntegrated: Bool {
      self == .diffieHellmanIntegrated || self == .ellipticIntegrated
    }
  }

  /// The secure-messaging cipher, the second arc below id-PACE or id-CA
  /// (ICAO 9303-11 section 9.2.3).
  internal enum Cipher: UInt, Sendable {
    /// `3DES-CBC-CBC(1)`.
    case tripleDes = 0x01

    /// `AES-CBC-CMAC-128(2)`.
    case aes128 = 0x02

    /// `AES-CBC-CMAC-192(3)`.
    case aes192 = 0x03

    /// `AES-CBC-CMAC-256(4)`.
    case aes256 = 0x04

    /// What this cipher is called in the specification.
    internal var name: String {
      switch self {
      case .tripleDes:
        "3DES-CBC-CBC"

      case .aes128:
        "AES-CBC-CMAC-128"

      case .aes192:
        "AES-CBC-CMAC-192"

      case .aes256:
        "AES-CBC-CMAC-256"
      }
    }
  }

  /// A registered mapping and cipher under id-PACE.
  internal struct Mechanism: Equatable, Sendable {
    internal let mapping: Mapping
    internal let cipher: Cipher

    internal var name: String { "PACE-" + mapping.name + "-" + cipher.name }

    internal var identifier: DerObjectIdentifier {
      idPace.appending(mapping.rawValue, cipher.rawValue)
    }

    /// The two mechanisms represented by PaceInfo.
    internal var supportedMapping: PaceMapping? {
      guard cipher == .aes256 else { return nil }
      switch mapping {
      case .ellipticGeneric:
        return .generic

      case .ellipticIntegrated:
        return .integrated

      case .diffieHellmanGeneric, .diffieHellmanIntegrated, .ellipticChipAuthentication:
        return nil
      }
    }

    internal init(_ selected: PaceMapping) {
      mapping = selected == .generic ? .ellipticGeneric : .ellipticIntegrated
      cipher = .aes256
    }

    /// Section 9.2.3 assigns no triple-DES suite for chip authentication mapping.
    internal init?(_ identifier: DerObjectIdentifier) {
      guard var arcs = identifier.suffix(after: idPace),
        let method = arcs.popFirst().flatMap(Mapping.init(rawValue:)),
        let algorithm = arcs.popFirst().flatMap(Cipher.init(rawValue:)),
        arcs.isEmpty, method != .ellipticChipAuthentication || algorithm != .tripleDes
      else { return nil }
      mapping = method
      cipher = algorithm
    }
  }

  /// bsi-de protocols(2) smartcard(2), ICAO Doc 9303 Part 11 section 9.2.3.
  internal static let smartcard = DerObjectIdentifier(registered: "0.4.0.127.0.7.2.2")

  /// id-PACE, ICAO Doc 9303 Part 11 section 9.2.3.
  private static let paceArc: UInt = 4
  private static let idPace = smartcard.appending(paceArc)
}

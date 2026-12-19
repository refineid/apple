// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Aggregate of personal data, security objects, and anti-cloning results
/// read from an ICAO Doc 9303 eMRTD application over PACE secure messaging.
///
/// Conforms to `CustomReflectable` with an empty mirror so personal identity
/// fields and biometric bytes never leak into diagnostic dumps.
public struct TravelDocumentData: CustomReflectable, Equatable, Sendable {
  /// Raw MRZ string extracted from `EF.DG1` (`5F 1F`).
  public let mrzString: String

  /// Typed, check-digit-verified TD1 or TD3 MRZ parsed from ``mrzString``.
  public let parsedMrz: TravelDocumentMrz?

  /// Encoded facial portrait extracted from `EF.DG2`, when recognized.
  public let faceImage: TravelDocumentImage?

  /// Displayed signature image extracted from `EF.DG7`, when provisioned and recognized.
  public let signatureImage: TravelDocumentImage?

  /// Raw `EF.DG7` bytes, when provisioned.
  public let dg7Bytes: Data?

  /// Raw `EF.DG11` (additional personal details) bytes, when provisioned.
  public let dg11Bytes: Data?

  /// Raw `EF.DG12` (additional document details) bytes, when provisioned.
  public let dg12Bytes: Data?

  /// Raw `EF.SOD` bytes, when provisioned.
  public let sodBytes: Data?

  /// Constant-time `EF.SOD` data-group hash verification over the read files.
  public let sodIntegrity: TravelDocumentIntegrity?

  /// Sorted data-group numbers announced by `EF.SOD`.
  public let dataGroups: [DataGroupNumber]

  /// Raw `EF.DG14` bytes, when provisioned.
  public let dg14Bytes: Data?

  /// Raw `EF.DG15` bytes, when provisioned.
  public let dg15Bytes: Data?

  /// Chip Authentication outcome when `EF.DG14` is present.
  public let chipAuthentication: ChipAuthentication.Outcome?

  /// Active Authentication outcome when `EF.DG15` carries a valid RSA public key.
  public let activeAuthentication: ActiveAuthentication.Outcome?

  /// Empty mirror so personal identity and biometric bytes are never printed.
  public var customMirror: Mirror {
    Mirror(self, children: EmptyCollection())
  }
}

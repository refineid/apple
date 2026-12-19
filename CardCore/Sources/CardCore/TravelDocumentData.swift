// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Aggregate of personal data, security objects, and anti-cloning results
/// read from an ICAO Doc 9303 eMRTD application over PACE secure messaging.
public struct TravelDocumentData: Equatable, Sendable {
  /// Raw MRZ string extracted from `EF.DG1` (`5F 1F`).
  public let mrzString: String

  /// Encoded facial portrait extracted from `EF.DG2`, when recognized.
  public let faceImage: TravelDocumentImage?

  /// Displayed signature image extracted from `EF.DG7`, when provisioned and recognized.
  public let signatureImage: TravelDocumentImage?

  /// Raw `EF.DG7` bytes, when provisioned.
  public let dg7Bytes: Data?

  /// Raw `EF.SOD` bytes, when provisioned.
  public let sodBytes: Data?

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
}

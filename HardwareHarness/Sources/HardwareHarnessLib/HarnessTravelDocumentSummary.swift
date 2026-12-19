// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Zero-PII summary of an ICAO Doc 9303 eMRTD read.
///
/// Confirms presence, sizes, formats, sorted `EF.SOD` data-group numbers,
/// Chip Authentication outcome, and Active Authentication outcome without
/// ever printing MRZ text or raw biometric bytes.
public struct HarnessTravelDocumentSummary: Equatable, Sendable {
  /// Whether `EF.DG1` yielded a non-empty MRZ string (contents omitted).
  public let hasMrz: Bool

  /// Parsed MRZ format (`TD1` or `TD3`), when check digits verified.
  public let mrzFormatLabel: String?

  /// Portrait image byte count, when `EF.DG2` decoded an image.
  public let portraitByteCount: Int?

  /// Portrait image format (`jpeg` or `jpeg2000`), when recognized.
  public let portraitFormat: String?

  /// Signature image byte count, when `EF.DG7` decoded an image.
  public let signatureByteCount: Int?

  /// Signature image format (`jpeg` or `jpeg2000`), when recognized.
  public let signatureFormat: String?

  /// Raw `EF.SOD` byte count, when present.
  public let sodByteCount: Int?

  /// Sorted data-group numbers announced by `EF.SOD`.
  public let dataGroups: [DataGroupNumber]

  /// `EF.SOD` data-group hash verification summary, when computed.
  public let sodIntegrityLabel: String?

  /// Chip Authentication outcome label, when `EF.DG14` was present.
  public let chipAuthenticationLabel: String?

  /// Active Authentication outcome label, when `EF.DG15` was present.
  public let activeAuthenticationLabel: String?

  /// Creates a sanitized travel-document summary directly.
  public init(
    hasMrz: Bool,
    portraitByteCount: Int?,
    portraitFormat: String?,
    signatureByteCount: Int?,
    signatureFormat: String?,
    sodByteCount: Int?,
    dataGroups: [DataGroupNumber],
    chipAuthenticationLabel: String?,
    activeAuthenticationLabel: String?,
    mrzFormatLabel: String? = nil,
    sodIntegrityLabel: String? = nil
  ) {
    self.hasMrz = hasMrz
    self.mrzFormatLabel = mrzFormatLabel
    self.portraitByteCount = portraitByteCount
    self.portraitFormat = portraitFormat
    self.signatureByteCount = signatureByteCount
    self.signatureFormat = signatureFormat
    self.sodByteCount = sodByteCount
    self.dataGroups = dataGroups
    self.sodIntegrityLabel = sodIntegrityLabel
    self.chipAuthenticationLabel = chipAuthenticationLabel
    self.activeAuthenticationLabel = activeAuthenticationLabel
  }

  /// Extracts a sanitized summary from `TravelDocumentData`.
  public init(document: TravelDocumentData) {
    self.init(
      hasMrz: !document.mrzString.isEmpty,
      portraitByteCount: document.faceImage?.bytes.count,
      portraitFormat: document.faceImage.map { Self.formatLabel($0.format) },
      signatureByteCount: document.signatureImage?.bytes.count,
      signatureFormat: document.signatureImage.map { Self.formatLabel($0.format) },
      sodByteCount: document.sodBytes?.count,
      dataGroups: document.dataGroups,
      chipAuthenticationLabel: document.chipAuthentication.map(Self.chipAuthLabel),
      activeAuthenticationLabel: document.activeAuthentication.map(Self.activeAuthLabel),
      mrzFormatLabel: document.parsedMrz.map { Self.mrzFormatLabel($0.format) },
      sodIntegrityLabel: document.sodIntegrity.map(Self.integrityLabel)
    )
  }

  private static func mrzFormatLabel(_ format: TravelDocumentMrz.Format) -> String {
    switch format {
    case .td1:
      "TD1"

    case .td3:
      "TD3"
    }
  }

  private static func integrityLabel(_ integrity: TravelDocumentIntegrity) -> String {
    if integrity.allMatched {
      return "verified(\(integrity.matchedGroups.count)dgs)"
    }
    let bad = integrity.mismatchedGroups.map { "DG\($0.rawValue)" }.joined(separator: ",")
    return "mismatch(\(bad))"
  }

  private static func formatLabel(_ format: TravelDocumentImage.Format) -> String {
    switch format {
    case .jpeg:
      "jpeg"

    case .jpeg2000:
      "jpeg2000"
    }
  }

  private static func chipAuthLabel(_ outcome: ChipAuthentication.Outcome) -> String {
    switch outcome {
    case .generalAuthenticateRejected(let status):
      String(format: "gaRejected(%04X)", status.encoded)

    case .mseRejected(let status):
      String(format: "mseRejected(%04X)", status.encoded)

    case .noSupportedProtocol:
      "noSupportedProtocol"

    case .unsupportedCurve:
      "unsupportedCurve"

    case .verificationFailed:
      "verificationFailed"

    case .verified(let protocolLabel):
      "verified(\(protocolLabel))"
    }
  }

  private static func activeAuthLabel(_ outcome: ActiveAuthentication.Outcome) -> String {
    switch outcome {
    case .cardRejected(let status):
      String(format: "cardRejected(%04X)", status.encoded)

    case .signatureInvalid(let failure):
      "signatureInvalid(\(failure))"

    case .verified(let hash, let recoverableMessageLength):
      "verified(\(hash),\(recoverableMessageLength)B)"
    }
  }

  /// Renders a single-line zero-PII diagnostic summary.
  public func formattedLine() -> String {
    var parts: [String] = []
    if let mrzFormatLabel {
      parts.append("DG1=present(\(mrzFormatLabel))")
    } else {
      parts.append("DG1=\(hasMrz ? "present" : "missing")")
    }
    if let portraitByteCount, let portraitFormat {
      parts.append("DG2=\(portraitByteCount)B(\(portraitFormat))")
    } else {
      parts.append("DG2=unparsed")
    }
    if let signatureByteCount, let signatureFormat {
      parts.append("DG7=\(signatureByteCount)B(\(signatureFormat))")
    }
    if let sodByteCount {
      let groups = dataGroups.map { "DG\($0.rawValue)" }.joined(separator: ",")
      parts.append("SOD=\(sodByteCount)B[\(groups)]")
    }
    if let sodIntegrityLabel {
      parts.append("SODHashes=\(sodIntegrityLabel)")
    }
    if let chipAuthenticationLabel {
      parts.append("CA=\(chipAuthenticationLabel)")
    }
    if let activeAuthenticationLabel {
      parts.append("AA=\(activeAuthenticationLabel)")
    }
    return parts.joined(separator: " ")
  }
}

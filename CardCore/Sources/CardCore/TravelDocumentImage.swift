// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// An image extracted from an eMRTD biometric or document group
/// (`EF.DG2` facial portrait or `EF.DG7` displayed signature).
public struct TravelDocumentImage: Equatable, Sendable {
  /// Encoded image format.
  public enum Format: Equatable, Sendable {
    /// ISO/IEC 10918-1 JPEG.
    case jpeg
    /// ISO/IEC 15444-1 JPEG 2000 (JP2 file box or raw codestream).
    case jpeg2000
  }

  /// Detected image format.
  public let format: Format

  /// Raw encoded image bytes starting at the format header.
  public let bytes: Data

  /// Scans `envelope` for a JPEG or JPEG 2000 magic header and extracts
  /// the embedded image starting at that header.
  public static func extract(from envelope: Data) -> Self? {
    if let range = envelope.range(of: Data(TravelDocumentValues.jpegMagic)) {
      return Self(format: .jpeg, bytes: Data(envelope[range.lowerBound...]))
    }
    if let range = envelope.range(of: Data(TravelDocumentValues.jpeg2000FileMagic)) {
      return Self(format: .jpeg2000, bytes: Data(envelope[range.lowerBound...]))
    }
    if let range = envelope.range(of: Data(TravelDocumentValues.jpeg2000CodestreamMagic)) {
      return Self(format: .jpeg2000, bytes: Data(envelope[range.lowerBound...]))
    }
    return nil
  }
}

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

  private static let jp2HeaderSize = MemoryLayout<UInt32>.size + codeBox.count
  private static let codeBox = Data("jp2c".utf8)
  /// ITU-T T.81 B.1.1.3 defines a marker as two octets.
  private static let markerSize = 2

  /// Detected image format.
  public let format: Format

  /// Raw encoded image bytes starting at the format header.
  public let bytes: Data

  /// Accept one encoded image, or the first such image in a DG2 or DG7.
  ///
  /// A later image, thumbnail, or template field is never appended.
  public static func extract(from envelope: Data) -> Self? {
    if let image = encoded(envelope) { return image }
    return portrait(envelope) ?? (try? displayedSignature(envelope))
  }

  /// Validate only raw image bytes here.
  ///
  /// This prevents a second group from being interpreted as an image.
  internal static func encoded(_ bytes: Data) -> Self? {
    let payload = Data(bytes)
    if payload.starts(with: TravelDocumentValues.jpegMagic), completeJpeg(payload) {
      return Self(format: .jpeg, bytes: payload)
    }
    if completeCodestream(payload) || completeJp2(payload) {
      return Self(format: .jpeg2000, bytes: payload)
    }
    return nil
  }

  /// Skip length-delimited segments, including EXIF thumbnails with an EOI
  /// of their own.
  ///
  /// Stuffed bytes and restart markers have no length.
  private static func completeJpeg(_ bytes: Data) -> Bool {
    var cursor = markerSize
    while cursor < bytes.endIndex {
      guard let marker = bytes[cursor...].firstIndex(of: ImageValues.markerIntroducer),
        marker + 1 < bytes.endIndex
      else { return false }
      let code = bytes[marker + 1]
      cursor = marker + markerSize
      if code == ImageValues.markerIntroducer {
        cursor -= 1
        continue
      }
      if code == 0 || ImageValues.restartMarkers.contains(code) { continue }
      if code == ImageValues.endMarker { return cursor == bytes.endIndex }
      guard code != ImageValues.startOfImage, cursor + markerSize <= bytes.endIndex else {
        return false
      }
      let length = number(bytes[cursor..<(cursor + markerSize)])
      guard length >= markerSize else { return false }
      cursor += length
    }
    return false
  }

  private static func completeCodestream(_ bytes: Data) -> Bool {
    bytes.starts(with: TravelDocumentValues.jpeg2000CodestreamMagic)
      && bytes.range(of: Data([ImageValues.markerIntroducer, ImageValues.endMarker]))?.upperBound
        == bytes.endIndex
  }

  private static func completeJp2(_ bytes: Data) -> Bool {
    guard bytes.starts(with: TravelDocumentValues.jpeg2000FileMagic) else { return false }
    var cursor = bytes.startIndex
    while cursor + jp2HeaderSize <= bytes.endIndex {
      let payload = cursor + jp2HeaderSize
      let length = number(bytes[cursor..<(cursor + MemoryLayout<UInt32>.size)])
      let end = length == 0 ? bytes.endIndex : cursor + length
      guard payload <= end, end <= bytes.endIndex else { return false }
      if bytes[(payload - codeBox.count)..<payload] == codeBox {
        return end == bytes.endIndex && completeCodestream(bytes[payload..<end])
      }
      cursor = end
    }
    return false
  }

  internal static func number(_ bytes: Data) -> Int {
    bytes.reduce(0) { ($0 << UInt8.bitWidth) | Int($1) }
  }
}

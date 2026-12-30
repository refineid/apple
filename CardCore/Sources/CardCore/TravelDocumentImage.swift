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

  /// ITU-T T.81 and T.800 markers consist of an introducer and a code.
  internal static let markerSize = MemoryLayout<UInt16>.size
  private static let segmentLengthSize = MemoryLayout<UInt16>.size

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
    if completeJpeg(payload) {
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
    guard bytes.starts(with: [ImageValues.markerIntroducer, ImageValues.startOfImage]) else {
      return false
    }
    var rest = bytes.dropFirst(markerSize)
    var sawScan = false
    while rest.count >= markerSize {
      guard rest.first == ImageValues.markerIntroducer else { return false }
      rest = rest.dropFirst()
      guard let code = rest.first else { return false }
      if code == ImageValues.markerIntroducer { continue }
      rest = rest.dropFirst()
      if code == ImageValues.endMarker { return sawScan && rest.isEmpty }
      guard code != ImageValues.startOfImage, code != ImageValues.stuffedZero,
        !ImageValues.restartMarkers.contains(code),
        let segment = readSegment(from: &rest)
      else { return false }
      if code == ImageValues.startOfScan {
        guard let count = segment.first.map(Int.init), ImageValues.scanComponents.contains(count),
          segment.count == ImageValues.scanFixedBytes + count * ImageValues.scanBytesPerComponent,
          let next = afterScan(rest)
        else { return false }
        sawScan = true
        rest = next
      }
    }
    return false
  }

  /// A scan must contain entropy-coded data.
  ///
  /// FF 00 encodes a data byte,
  /// while fill bytes and restart markers do not contribute data.
  private static func afterScan(_ bytes: Data) -> Data? {
    var rest = bytes
    var hasData = false
    while let marker = rest.firstIndex(of: ImageValues.markerIntroducer) {
      if marker > rest.startIndex { hasData = true }
      rest = rest[marker...]
      guard let code = rest.dropFirst().first else { return nil }
      if code == ImageValues.markerIntroducer {
        rest = rest.dropFirst()
      } else if code == ImageValues.stuffedZero || ImageValues.restartMarkers.contains(code) {
        if code == ImageValues.stuffedZero { hasData = true }
        rest = rest.dropFirst(markerSize)
      } else {
        return hasData ? rest : nil
      }
    }
    return nil
  }

  /// Length includes its own two octets but excludes the marker.
  internal static func readSegment(from bytes: inout Data) -> Data? {
    guard bytes.count >= segmentLengthSize else { return nil }
    let size = number(bytes.prefix(segmentLengthSize))
    guard size >= segmentLengthSize, size <= bytes.count else { return nil }
    let value = bytes.prefix(size).dropFirst(segmentLengthSize)
    bytes = bytes.dropFirst(size)
    return value
  }

  internal static func number(_ bytes: Data) -> Int {
    bytes.reduce(0) { ($0 << UInt8.bitWidth) | Int($1) }
  }
}

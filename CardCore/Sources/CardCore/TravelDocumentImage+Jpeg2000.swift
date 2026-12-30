// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension TravelDocumentImage {
  private typealias Marker = ImageValues.Codestream

  /// Check ITU-T T.800 Annex A framing, without decoding pixel data.
  ///
  /// The main header starts with SIZ and contains coding and quantization
  /// defaults. Length-delimited segments can contain arbitrary marker bytes.
  internal static func completeCodestream(_ bytes: Data) -> Bool {
    var rest = bytes
    guard takeMarker(from: &rest) == Marker.start,
      takeMarker(from: &rest) == Marker.size,
      let size = readSegment(from: &rest), validImageSize(size)
    else { return false }
    var coding = false
    var quantization = false
    while let code = takeMarker(from: &rest) {
      if code == Marker.tile {
        return coding && quantization && completeTiles(rest)
      }
      guard isHeaderSegment(code), let value = readSegment(from: &rest), !value.isEmpty else {
        return false
      }
      if code == Marker.codingStyle { coding = true }
      if code == Marker.quantization { quantization = true }
    }
    return false
  }

  private static func validImageSize(_ payload: Data) -> Bool {
    guard payload.count >= Marker.fixedSizeBytes else { return false }
    let count = number(payload.prefix(Marker.fixedSizeBytes).suffix(MemoryLayout<UInt16>.size))
    return count > 0 && payload.count == Marker.fixedSizeBytes + Marker.bytesPerComponent * count
  }

  private static func takeMarker(from bytes: inout Data) -> UInt16? {
    guard bytes.count >= markerSize, bytes.first == ImageValues.markerIntroducer else { return nil }
    let code = UInt16(number(bytes.prefix(markerSize)))
    bytes = bytes.dropFirst(markerSize)
    return code
  }

  private static func isHeaderSegment(_ code: UInt16) -> Bool {
    code != Marker.start && code != Marker.size && code != Marker.end
      && code != Marker.tile && code != Marker.data
  }

  /// The SOT marker has already been consumed.
  ///
  /// Psot includes that marker.
  /// A zero Psot identifies the final tile part, which ends at EOC.
  private static func completeTiles(_ bytes: Data) -> Bool {
    var rest = bytes
    while let payload = readSegment(from: &rest), payload.count == Marker.tileHeaderBytes {
      let length = number(
        payload.dropFirst(MemoryLayout<UInt16>.size).prefix(MemoryLayout<UInt32>.size))
      let header = markerSize + MemoryLayout<UInt16>.size + payload.count
      let size = length == 0 ? rest.count - markerSize : length - header
      guard size >= markerSize, size <= rest.count, validTile(rest.prefix(size)) else {
        return false
      }
      rest = rest.dropFirst(size)
      let next = takeMarker(from: &rest)
      if next == Marker.end { return rest.isEmpty }
      guard next == Marker.tile else { return false }
    }
    return false
  }

  private static func validTile(_ tile: Data) -> Bool {
    var rest = tile
    while let code = takeMarker(from: &rest) {
      if code == Marker.data { return validPackets(rest) }
      guard isHeaderSegment(code), readSegment(from: &rest) != nil else { return false }
    }
    return false
  }

  /// SOP carries a two-byte packet number which can itself look like
  /// SOT or EOC (ITU-T T.800 A.8.1).
  private static func validPackets(_ bytes: Data) -> Bool {
    var rest = bytes
    while let offset = rest.firstIndex(of: ImageValues.markerIntroducer) {
      rest = rest[offset...]
      guard let code = takeMarker(from: &rest) else { return false }
      switch code {
      case Marker.tile, Marker.end:
        return false
      case Marker.packet:
        guard readSegment(from: &rest)?.count == MemoryLayout<UInt16>.size else { return false }
      default:
        continue
      }
    }
    return true
  }

  /// ITU-T T.800 Annex I permits metadata boxes after the codestream.
  internal static func completeJp2(_ bytes: Data) -> Bool {
    var rest = bytes
    let signatureSize =
      MemoryLayout<UInt32>.size + ImageValues.signatureBox.count
      + ImageValues.signaturePayload.count
    guard number(bytes.prefix(MemoryLayout<UInt32>.size)) == signatureSize,
      let signature = readBox(from: &rest), signature.type == ImageValues.signatureBox,
      signature.value == ImageValues.signaturePayload
    else { return false }
    var found = false
    while !rest.isEmpty {
      guard let box = readBox(from: &rest), box.type != ImageValues.signatureBox else {
        return false
      }
      if box.type == ImageValues.codeBox {
        guard !found, completeCodestream(box.value) else { return false }
        found = true
      }
    }
    return found
  }

  /// LBox 0 extends to EOF.
  ///
  /// LBox 1 introduces a 64-bit XLBox length.
  private static func readBox(from bytes: inout Data) -> (type: Data, value: Data)? {
    let width = MemoryLayout<UInt32>.size
    var header = width + ImageValues.signatureBox.count
    guard bytes.count >= header else { return nil }
    let type = bytes.prefix(header).dropFirst(width)
    var size = number(bytes.prefix(width))
    if size == 0 {
      size = bytes.count
    } else if size == 1 {
      let extra = bytes.dropFirst(header)
      header += MemoryLayout<UInt64>.size
      guard bytes.count >= header,
        let length = Int(
          exactly: extra.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian })
      else { return nil }
      size = length
    }
    guard size >= header, size <= bytes.count else { return nil }
    let value = bytes.prefix(size).dropFirst(header)
    bytes = bytes.dropFirst(size)
    return (type, value)
  }
}

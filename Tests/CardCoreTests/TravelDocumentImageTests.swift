// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

@Suite
internal struct TravelDocumentImageTests {
  private static let jpeg = WireHex.data("FFD8FFE10006FFD8FFD9FFDA0008010100003F0001FF0002FFD9")
  /// ITU-T T.800 Annex A, one component and a single tile part.
  private static let mainHeader = WireHex.data(
    "FF4FFF510029000000000001000000010000000000000000"
      + "000000010000000100000000000000000001070101"
      + "FF52000C00000001000004040001FF5C00044040")
  private static let tile = WireHex.data("FF90000A00000000000F0001FF9300FFD9")
  internal static let stream = mainHeader + tile
  private static let file = WireHex.data("0000000C6A5020200D0A870A0000005A6A703263") + stream

  private static func field(_ tag: String, _ value: Data) -> Data {
    if let short = UInt8(exactly: value.count) {
      return WireHex.data(tag + "81") + Data([short]) + value
    }
    let size = withUnsafeBytes(of: UInt16(value.count).bigEndian) { Data($0) }
    return WireHex.data(tag + "82") + size + value
  }

  /// Independent ISO 19794-5 010 wire fixture.
  ///
  /// A feature point precedes each image's metadata. The header includes a decoy JPEG.
  internal static func face(_ image: Data) -> Data {
    let attributes = WireHex.data("00010000000000000000000000000000")
    let feature = WireHex.data("0101001000100000")
    let kind = image.starts(with: WireHex.data("FFD8")) ? "00" : "01"
    let information = WireHex.data("00" + kind + "00100010000000000000")
    let block = sized(attributes + feature + information + image)
    return portrait(WireHex.data("0002") + block + block)
  }

  /// Recompute all enclosing lengths even when a nested field is incomplete.
  private static func portrait(_ body: Data) -> Data {
    let version = Data("FAC\u{0}010\u{0}".utf8)
    let record = version + sized(body, prefixSize: version.count)
    let template = field("A1", jpeg) + field("5F2E", record)
    let group = WireHex.data("020101") + field("7F60", template)
    return field("75", field("7F61", group))
  }

  private static func sized(_ content: Data, prefixSize: Int = 0) -> Data {
    let size = UInt32(prefixSize + MemoryLayout<UInt32>.size + content.count)
    return withUnsafeBytes(of: size.bigEndian) { Data($0) } + content
  }

  @Test
  internal func zeroFeaturesAndEveryTruncation() {
    // ISO 19794-5 010 record, one face and no feature points. All tags
    // and lengths are independent of the fixture builder above.
    let vector = WireHex.data(
      "754E7F614B0201017F6045A1005F2E404641430030313000000000400001"
        + "0000003200000000000000000000000000000000"
        + "000000100010000000000000FFD8FFDA0008010100003F0001FF0002FFD9")
    let slice = (WireHex.data("00") + vector).dropFirst()
    let expected = WireHex.data("FFD8FFDA0008010100003F0001FF0002FFD9")
    #expect(TravelDocumentImage.extract(from: slice)?.bytes == expected)
    for end in vector.indices {
      #expect(TravelDocumentImage.extract(from: vector.prefix(upTo: end)) == nil)
    }
  }

  @Test
  internal func shortFieldsInsideCompleteEnvelopes() {
    let one = WireHex.data("0001")
    let attributes = WireHex.data("00010000000000000000000000000000")
    let feature = WireHex.data("0101001000100000")
    let information = WireHex.data("000000100010000000000000")
    let block = attributes + feature + information + Self.jpeg
    let valid = Self.sized(block)
    #expect(TravelDocumentImage.extract(from: Self.portrait(one + valid))?.bytes == Self.jpeg)
    #expect(TravelDocumentImage.extract(from: Self.portrait(one.dropLast())) == nil)
    for end in block.indices {
      let partial = Self.sized(block.prefix(upTo: end))
      let single = Self.portrait(one + partial)
      let second = Self.portrait(WireHex.data("0002") + valid + partial)
      #expect(TravelDocumentImage.extract(from: single) == nil)
      if end <= attributes.count + feature.count + information.count {
        #expect(TravelDocumentImage.extract(from: second) == nil)
      }
    }
  }

  @Test
  internal func imageBytesCannotReplaceAGroupOrUseAnotherGroupsTag() {
    let face = Self.face(Self.jpeg)
    let signature = Self.field("67", WireHex.data("020101") + Self.field("5F43", Self.jpeg))
    #expect(TravelDocumentImage.extract(from: face, group: .dg2)?.bytes == Self.jpeg)
    #expect(TravelDocumentImage.extract(from: signature, group: .dg7)?.bytes == Self.jpeg)
    #expect(TravelDocumentImage.extract(from: face, group: .dg7) == nil)
    #expect(TravelDocumentImage.extract(from: signature, group: .dg2) == nil)
    #expect(TravelDocumentImage.extract(from: Self.jpeg, group: .dg7) == nil)
    for wrapped in [face, signature] {
      let nested = Self.field("67", WireHex.data("020101") + Self.field("5F43", wrapped))
      #expect(TravelDocumentImage.extract(from: nested) == nil)
    }
  }

  @Test
  internal func extractsOnlyFirstEncodedImage() {
    for image in [Self.jpeg, Self.stream, Self.file] {
      let signatures =
        WireHex.data("020102")
        + Self.field("5F43", image) + Self.field("5F43", Self.jpeg)
      let signature = Self.field("67", signatures)
      #expect(TravelDocumentImage.extract(from: signature)?.bytes == image)
      #expect(TravelDocumentImage.extract(from: Self.face(image))?.bytes == image)
    }
  }

  @Test
  internal func incorrectCountsOrMetadataAreRejected() throws {
    let first = Self.field("5F43", Self.jpeg)
    for count: UInt8 in [0, 2] {
      let signatures = Self.field("67", WireHex.data("0201") + Data([count]) + first)
      #expect(TravelDocumentImage.extract(from: signatures) == nil)
    }
    var brokenSignature = Self.file
    brokenSignature[10] ^= 1
    #expect(TravelDocumentImage.extract(from: brokenSignature) == nil)
    let valid = Self.face(Self.jpeg)
    let header = try #require(valid.range(of: Data("FAC\0".utf8)))
    for offset in [4, 11, 13, 17, 43] {
      var invalid = valid
      invalid[header.lowerBound + offset] ^= 1
      #expect(TravelDocumentImage.extract(from: invalid) == nil)
    }
    let group = try #require(valid.range(of: WireHex.data("0201017F60")))
    var mismatched = valid
    mismatched[group.lowerBound + 2] = 2
    #expect(TravelDocumentImage.extract(from: mismatched) == nil)
    #expect(TravelDocumentImage.extract(from: valid + Self.jpeg) == nil)
  }

  @Test
  internal func imagesRequireAScanOrAWellFormedSignatureBox() {
    let multipleScans = WireHex.data("FFD8FFDA000801010000000001FFDA0008010100013F0002FFD9")
    #expect(TravelDocumentImage.extract(from: multipleScans)?.bytes == multipleScans)
    for hex in [
      "FFD8FFD9", "FFD8FFE00002FFD9", "FFD8FFDA0002FFD9", "FF4FFF51FFD9",
      "FFD8FFDA0008010100003F0001FFDA0008010100003F00FFD9",
      "FFD8FFDA0008010100003F00FFDA0008010100003F0001FFD9",
      "FFD8FFDA000201FFD9", "FFD8FFDA0008020100003F0001FFD9", "FF4FFF510002FFD9",
    ] {
      #expect(TravelDocumentImage.extract(from: WireHex.data(hex)) == nil)
    }
    let signature = WireHex.data("0000000C6A5020200D0A870A")
    #expect(TravelDocumentImage.extract(from: signature + Self.file) == nil)
    let toEnd = signature + WireHex.data("000000006A703263") + Self.stream
    #expect(TravelDocumentImage.extract(from: toEnd)?.bytes == toEnd)
  }

  @Test
  internal func codestreamBoundsAndMetadata() {
    let longSignature = WireHex.data("000000016A50202000000000000000140D0A870A")
    let wrong = longSignature + WireHex.data("000000006A703263") + Self.stream
    #expect(TravelDocumentImage.extract(from: wrong) == nil)
    for packet in ["FF90", "FFD9"] {
      let packetTile = WireHex.data("FF90000A0000000000150001FF93FF910004" + packet + "00FFD9")
      let withPacket = Self.mainHeader + packetTile
      #expect(TravelDocumentImage.extract(from: withPacket)?.bytes == withPacket)
    }
    let comment = WireHex.data("FF6400060000FFD9")
    let withComment = Self.mainHeader + comment + Self.tile
    #expect(TravelDocumentImage.extract(from: withComment)?.bytes == withComment)
    let last = Self.mainHeader + WireHex.data("FF90000A0000000000000001FF9300FFD9")
    #expect(TravelDocumentImage.extract(from: last)?.bytes == last)
    for hex in ["FFD9", "FF90000A0000000000100001FF9300FFD9", "FF90000A00000000000F0001FFD900FFD9"]
    {
      #expect(TravelDocumentImage.extract(from: Self.mainHeader + WireHex.data(hex)) == nil)
    }
    let metadata = WireHex.data("00000001786D6C2000000000000000143C782F3E")
    let extended = Self.file + metadata
    #expect(TravelDocumentImage.extract(from: extended)?.bytes == extended)
    let invalid = WireHex.data("00000001786D6C20FFFFFFFFFFFFFFFF")
    #expect(TravelDocumentImage.extract(from: Self.file + invalid) == nil)
    #expect(TravelDocumentImage.extract(from: Self.file + metadata.dropLast()) == nil)
  }

  @Test
  internal func truncatedAndConcatenatedImagesAreRejected() {
    for image in [Self.jpeg, Self.stream, Self.file] {
      for invalid in [Data(image.dropLast()), image + Self.jpeg] {
        #expect(TravelDocumentImage.extract(from: invalid) == nil)
        #expect(TravelDocumentImage.extract(from: Self.face(invalid)) == nil)
      }
      let truncated = Self.face(image).dropLast()
      #expect(TravelDocumentImage.extract(from: truncated) == nil)
    }
  }
}

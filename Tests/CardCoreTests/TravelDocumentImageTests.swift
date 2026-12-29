// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

@Suite
internal struct TravelDocumentImageTests {
  private static let jpeg = WireHex.data("FFD8FFE10006FFD8FFD9FFDA000201FF0002FFD9")
  private static let stream = WireHex.data("FF4FFF510002FFD9")
  private static let file = WireHex.data("0000000C6A5020200D0A870A000000106A703263") + stream

  private static func field(_ tag: String, _ value: Data) -> Data {
    WireHex.data(tag + "81") + Data([UInt8(value.count)]) + value
  }

  /// Independent ISO 19794-5 010 wire fixture.
  ///
  /// A feature point precedes each image's metadata. The header includes a decoy JPEG.
  private static func face(_ image: Data) -> Data {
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
      "75487F61450201017F603FA1005F2E3A46414300303130000000003A0001"
        + "0000002C00000000000000000000000000000000"
        + "000000100010000000000000FFD8FFDA000201FF0002FFD9")
    let slice = (WireHex.data("00") + vector).dropFirst()
    let expected = WireHex.data("FFD8FFDA000201FF0002FFD9")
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

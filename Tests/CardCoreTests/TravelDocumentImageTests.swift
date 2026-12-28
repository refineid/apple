// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct TravelDocumentImageTests {
  private static let jpeg = Data([
    0xFF, 0xD8, 0xFF, 0xE1, 0, 6, 0xFF, 0xD8, 0xFF, 0xD9,
    0xFF, 0xDA, 0, 2, 1, 0xFF, 0, 2, 0xFF, 0xD9,
  ])
  private static let stream = Data([0xFF, 0x4F, 0xFF, 0x51, 0, 2, 0xFF, 0xD9])
  private static let file =
    Data([
      0, 0, 0, 12, 0x6A, 0x50, 0x20, 0x20, 13, 10, 0x87, 10,
      0, 0, 0, 16, 0x6A, 0x70, 0x32, 0x63,
    ]) + stream

  private static func field(_ tag: [UInt8], _ value: Data) -> Data {
    Data(tag + [0x81, UInt8(value.count)]) + value
  }

  private static func face(_ image: Data) -> Data {
    let count = UInt8(image.count + 40)
    var block = Data([0, 0, 0, count, 0, 1]) + Data(repeating: 0, count: 34) + image
    if !image.starts(with: [0xFF, 0xD8]) { block[29] = 1 }
    let record =
      Data("FAC\0".utf8) + Data("010\0".utf8)
      + Data([0, 0, 0, 14 + 2 * count, 0, 2]) + block + block
    let template = field([0xA1], jpeg) + field([0x5F, 0x2E], record)
    let group = Data([2, 1, 1]) + field([0x7F, 0x60], template)
    return field([0x75], field([0x7F, 0x61], group))
  }

  @Test
  internal func extractsOnlyFirstEncodedImage() {
    for image in [Self.jpeg, Self.stream, Self.file] {
      let signatures =
        Data([2, 1, 2])
        + Self.field([0x5F, 0x43], image) + Self.field([0x5F, 0x43], Self.jpeg)
      let signature = Self.field([0x67], signatures)
      #expect(TravelDocumentImage.extract(from: signature)?.bytes == image)
      #expect(TravelDocumentImage.extract(from: Self.face(image))?.bytes == image)
    }
  }

  @Test
  internal func incorrectCountsOrMetadataAreRejected() throws {
    let first = Self.field([0x5F, 0x43], Self.jpeg)
    for count: UInt8 in [0, 2] {
      let signatures = Self.field([0x67], Data([2, 1, count]) + first)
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
    let group = try #require(valid.range(of: Data([2, 1, 1, 0x7F, 0x60])))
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

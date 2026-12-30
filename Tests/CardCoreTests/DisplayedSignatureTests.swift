// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

/// Reading the holder's handwritten signature out of a DG7 template
/// (ICAO 9303-10), and refusing what cannot be carried into a
/// document.
@Suite
internal struct DisplayedSignatureTests {
  /// A framed JPEG scan with a stuffed octet and an end marker.
  private static let jpeg = WireHex.data("FFD8FFDA0008010100003F0001FF0002FFD9")

  /// A JPEG 2000 codestream, which the specification permits and this
  /// does not carry.
  private static let jpeg2000 = TravelDocumentImageTests.stream

  /// Use independent short-form BER vectors for the card reader.
  private static func element(_ tag: String, _ content: Data) -> Data {
    WireHex.data(tag) + Data([UInt8(content.count)]) + content
  }

  private static func dataGroup(
    instances: UInt8,
    image: Data,
    imageTag: String = "5F43"
  ) -> Data {
    let count = Self.element("02", Data([instances]))
    return Self.element("67", count + Self.element(imageTag, image))
  }

  @Test
  internal func signatureRequiresTheExactCountAndBoundaries() {
    let signature = Self.element("5F43", Self.jpeg)
    let one = WireHex.data("020101")
    let body = one + signature
    let valid = Self.element("67", body)
    for invalid in [
      Self.element("67", WireHex.data("020102") + signature),
      Self.element("67", WireHex.data("02020100") + signature),
      Self.element("67", signature + one),
      Self.element("67", body + signature),
      Self.element("67", body + WireHex.data("5F")),
      valid + signature,
      Self.element("5F67", body),
      Self.element("67", one + signature.dropLast()) + Self.jpeg.suffix(1),
    ] {
      #expect(throws: DisplayedSignature.Failure.notADataGroup) {
        try DisplayedSignature.image(inDataGroup: invalid)
      }
      #expect(TravelDocumentImage.extract(from: invalid) == nil)
    }
  }

  @Test
  internal func refusesTruncatedAndConcatenatedSignatureImages() {
    for invalid in [
      WireHex.data("FFD8FFE00010"), Data(Self.jpeg.dropLast()), Self.jpeg + Self.jpeg,
    ] {
      let group = Self.dataGroup(instances: 1, image: invalid)
      #expect(throws: DisplayedSignature.Failure.unsupportedImageFormat) {
        try DisplayedSignature.image(inDataGroup: group)
      }
    }
  }

  @Test
  internal func laterSignaturesStaySeparate() throws {
    let fields =
      WireHex.data("020102") + Self.element("5F43", Self.jpeg) + Self.element("5F43", Self.jpeg2000)
    let group = Self.element("67", fields)
    #expect(try DisplayedSignature.image(inDataGroup: group).bytes == Self.jpeg)
    #expect(TravelDocumentImage.extract(from: group)?.bytes == Self.jpeg)
  }

  @Test
  internal func theSignatureImageIsRead() throws {
    let group = Self.dataGroup(instances: 1, image: Self.jpeg)

    let image = try DisplayedSignature.image(inDataGroup: group)

    #expect(image.bytes == Self.jpeg)
    #expect(image.isJpeg)
  }

  @Test
  internal func aTemplateClaimingNoInstancesIsRefused() {
    // The count is read rather than assumed; a template that says it
    // holds nothing is not quietly read anyway.
    let group = Self.dataGroup(instances: 0, image: Self.jpeg)

    #expect(throws: DisplayedSignature.Failure.notADataGroup) {
      _ = try DisplayedSignature.image(inDataGroup: group)
    }
  }

  @Test
  internal func aJpeg2000ImageIsRefusedRatherThanHalfSupported() {
    // PDF can carry JPEG 2000, but not every reader draws it, and a
    // signature that renders on one machine and not another is worse
    // than none.
    let group = Self.dataGroup(instances: 1, image: Self.jpeg2000)

    #expect(throws: DisplayedSignature.Failure.unsupportedImageFormat) {
      _ = try DisplayedSignature.image(inDataGroup: group)
    }
  }

  @Test
  internal func somethingThatIsNotADataGroupIsRefused() {
    #expect(throws: DisplayedSignature.Failure.notADataGroup) {
      _ = try DisplayedSignature.image(inDataGroup: Data())
    }
    #expect(throws: DisplayedSignature.Failure.notADataGroup) {
      _ = try DisplayedSignature.image(
        inDataGroup: Self.element("61", Self.jpeg)
      )
    }
  }

  @Test
  internal func aTemplateWithoutAnImageElementIsRefused() {
    let group = Self.dataGroup(
      instances: 1, image: Self.jpeg, imageTag: "5F2E"
    )

    #expect(throws: DisplayedSignature.Failure.noImage) {
      _ = try DisplayedSignature.image(inDataGroup: group)
    }
  }
}

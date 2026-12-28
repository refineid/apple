// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  @testable import CardCore
  import Foundation
  import ImageIO
  import RappEngine
  import Testing
  import UniformTypeIdentifiers

  @testable import RefineIDTestHost

  @Suite
  internal struct RemoteTravelResultTests {
    private static func jpeg(width: Int) throws -> Data {
      let context = try #require(
        CGContext(
          data: nil, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      let image = try #require(context.makeImage())
      let encoded = NSMutableData()
      let destination = try #require(
        CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil))
      CGImageDestinationAddImage(destination, image, nil)
      try #require(CGImageDestinationFinalize(destination))
      return encoded as Data
    }

    #if REFINEID_LOCAL_CARD
      @Test
      internal func approvedFieldsRequireTheirOwnMatchingDigest() throws {
        let image = try Self.jpeg(width: 2)
        let raw =
          "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
          + "L898902C36UTO7408122F1204159ZE184226B<<<<<10"
        let request = try #require(RappTravelRequest(fields: .images))
        let encoded = try #require(TravelDocumentImage.extract(from: image))
        func document(_ groups: [DataGroupNumber], face: TravelDocumentImage) -> TravelDocumentData
        {
          TravelDocumentData(
            mrzString: raw, parsedMrz: TravelDocumentMrz(rawMrz: raw), faceImage: face,
            signatureImage: nil, dg7Bytes: nil, dg11Bytes: nil, dg12Bytes: nil, sodBytes: nil,
            sodIntegrity: TravelDocumentIntegrity(
              algorithm: .sha256, matchedGroups: groups, mismatchedGroups: []),
            dataGroups: [.dg1, .dg2], dg14Bytes: nil, dg15Bytes: nil,
            chipAuthentication: nil, activeAuthentication: nil)
        }
        let result = try TravelTransfer.project(
          document([.dg1, .dg2], face: encoded), for: request)
        #expect(result.portrait == image)
        #expect(result.holderName == nil && result.documentNumber == nil && result.signature == nil)
        #expect(throws: CancellationError.self) {
          try TravelTransfer.project(document([.dg1], face: encoded), for: request)
        }
        let truncated = TravelDocumentImage(format: .jpeg, bytes: Data(image.prefix(4)))
        #expect(throws: CancellationError.self) {
          try TravelTransfer.project(document([.dg1, .dg2], face: truncated), for: request)
        }
      }
    #endif

    @Test
    internal func oneImageCanBeRenderedAndCopiedWithoutAnother() throws {
      let face = try Self.jpeg(width: 2)
      let request = try #require(RappTravelRequest(fields: .images))
      let complete = try #require(
        RappTravelResult(
          request: request, portrait: face, signature: nil, holderName: nil, documentNumber: nil))
      let result = try #require(RemoteTravelResult(complete))
      #expect(result.signature == nil)
      let portrait = try #require(result.portrait)
      let pixels = try #require(TravelDocumentImageRenderer.decode(portrait))
      let bytes = try #require(TravelDocumentImageRenderer.png(pixels))
      let source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
      #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
      let rendered = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
      #expect(rendered.width == 2 && rendered.height == 1)
    }

    @Test
    internal func invalidOrOversizeSecondImageWithholdsEveryField() throws {
      let face = try Self.jpeg(width: 2)
      let invalid = Data(face.prefix(4))
      let oversized = try Self.jpeg(width: 4_097)
      let request = try #require(RappTravelRequest(fields: .all))
      for mark in [invalid, oversized] {
        let wire = try #require(
          RappTravelResult(
            request: request, portrait: face, signature: mark,
            holderName: "Specimen", documentNumber: "Sample"))
        #expect(RemoteTravelResult(wire) == nil)
      }
    }
  }
#endif

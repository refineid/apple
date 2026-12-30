// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  @testable import CardCore
  import CoreGraphics
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  @Suite
  internal struct TravelDocumentPresentationTests {
    private static let finnish = Locale(identifier: "fi_FI")
    private static let english = Locale(identifier: "en_US")

    @Test
    internal func headingAndExportUseDifferentNameOrders() {
      let details = TravelDocumentPresentation(values: [
        .surname: "EXAMPLE-O'NEIL", .givenNames: "TEST McSample", .documentNumber: "SPECIMEN",
      ])
      #expect(details.heading == "Test McSample Example-O'Neil")
      #expect(
        details.filename(for: .portrait, fileExtension: "jpg")
          == "EXAMPLE-O'NEIL TEST McSample - Portrait.jpg")
      #expect(
        details.filename(for: .signature, fileExtension: "j2k")
          == "EXAMPLE-O'NEIL TEST McSample - Signature.j2k")
      let unnamed = TravelDocumentPresentation(values: [:])
      #expect(unnamed.heading.isEmpty)
      #expect(unnamed.filename(for: .portrait, fileExtension: "jp2") == "RefineID - Portrait.jp2")
    }

    @Test
    internal func holderHeadingNeverGuessesPartsOfACommonName() throws {
      let certificate = try MockCardCertificate.makeCertificate(commonName: "TEST HOLDER")
      let name = "Test Holder"
      #expect(TravelIdentity.displayName(certificate: certificate, fallback: name) == name)
      #expect(TravelIdentity.displayName(certificate: Data(), fallback: name) == name)
    }

    @Test
    internal func finnishCardCombinesNamesAndOmitsSharedFinnishCountry() {
      let details = TravelDocumentPresentation(values: [
        .surname: "SAMPLE", .sex: "X", .dateOfBirth: "2000-02-01", .personalNumber: "TEST",
        .nationality: "FIN", .issuingCountry: "FIN", .documentType: "TD1",
        .documentNumber: "SPECIMEN", .dateOfExpiry: "2030-10-09",
      ])
      let rows = details.rows(locale: Self.finnish)
      #expect(details.heading == "Sample")
      #expect(rows.map(\.field) == [.documentNumber, .dateOfExpiry])
      #expect(rows.map(\.value) == ["SPECIMEN", "9.10.2030"])
      #expect(rows.first { $0.field == .documentNumber }?.label == String(localized: "Card number"))
      let translated = details.rows(locale: Self.english)
      #expect(translated.filter { $0.value == "FIN" }.count == 1)
      #expect(translated.map(\.field) == [.nationality, .documentNumber, .dateOfExpiry])
      #expect(translated.last?.value == "Oct 9, 2030")
    }

    @Test
    internal func passportDistinguishesNationalityFromIssuingCountry() {
      let document = TravelDocumentPresentation(values: [
        .nationality: "UTO", .issuingCountry: "FIN", .documentType: "TD3",
        .documentNumber: "SPECIMEN", .dateOfBirth: "2000-02-01", .personalNumber: "TEST",
      ])
      let rows = document.rows(locale: Self.finnish)
      #expect(rows.map(\.field) == [.nationality, .issuingCountry, .documentNumber])
      #expect(rows.last?.label == String(localized: "Passport"))
      let same = TravelDocumentPresentation(values: [.nationality: "UTO", .issuingCountry: "UTO"])
      #expect(same.rows(locale: Self.finnish).map(\.value) == ["UTO"])
    }

    @Test
    internal func originalBytesKeepTheirEncoding() {
      let images: [(TravelDocumentImage, String)] = [
        (.init(format: .jpeg, bytes: Data([0xFF, 0xD8, 0xFF])), "jpg"),
        (.init(format: .jpeg2000, bytes: Data([0, 0, 0, 12])), "jp2"),
        (.init(format: .jpeg2000, bytes: Data([0xFF, 0x4F, 0xFF, 0x51])), "j2k"),
      ]
      for (image, suffix) in images {
        let export = TravelDocumentImageExport(image: image)
        #expect(export.fileExtension == suffix)
        #expect(export.bytes == image.bytes)
      }
    }

    @Test
    internal func onlyConnectedPaperFadesInThePreview() throws {
      let width = 60
      let context = try #require(
        CGContext(
          data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      func fill(_ inset: Int, _ color: CGColor) {
        let size = width - 2 * inset
        context.setFillColor(color)
        context.fill(CGRect(x: inset, y: inset, width: size, height: size))
      }
      fill(0, CGColor(gray: 0, alpha: 1))
      fill(1, CGColor(gray: 0.8, alpha: 1))
      fill(15, CGColor(red: 1, green: 0.9, blue: 0.7, alpha: 1))
      fill(20, CGColor(gray: 1, alpha: 1))
      let original = try #require(context.makeImage())
      let preview = TravelPortraitPreview.render(original)
      let alpha = try #require(
        CGContext(
          data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: width,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
      let bounds = CGRect(x: 0, y: 0, width: width, height: width)
      alpha.setFillColor(gray: 0, alpha: 1)
      alpha.fill(bounds)
      alpha.draw(preview, in: bounds)
      let samples = Data(bytes: try #require(alpha.data), count: width * width)
      let middle = width * width / 2
      #expect(samples[middle + 5] == 0)
      #expect(samples[middle + 17] > 0)
      #expect(samples[middle + 30] == 255)
      alpha.draw(original, in: bounds)
      let source = Data(bytes: try #require(alpha.data), count: width * width)
      #expect(source[middle + 5] > 0)
    }

    // Core's emrtd/preview vectors use the same premultiplied BGRA bytes.
    @Test
    internal func whiteSpillIsRemovedFromFineHair() {
      let white = UInt32.max
      let mixed: UInt32 = 0xFF91_9191
      let hair: UInt32 = 0xFF23_2323
      let tint: UInt32 = 0xFFFF_EEE6
      let row = [white, mixed, hair, hair, hair, hair, tint, white]
      let middle = [white, mixed, hair, white, hair, white, tint, white]
      var scan = row + middle + row
      scan.withUnsafeMutableBufferPointer { TravelPortraitPreview.mask($0, width: row.count) }
      let result = Array(scan.dropFirst(row.count).prefix(row.count))
      #expect(result == [0, 0x7F11_1111, hair, white, hair, 0, 0, 0])
    }

    @Test
    internal func greyPaperGivesSymmetricPremultipliedEdges() {
      let width = 40
      let center = width / 2
      let paper: UInt32 = 0xFFCD_CDCD
      let edge: UInt32 = 0xFFA0_9182
      let hair: UInt32 = 0xFF73_5537
      var row = [UInt32](repeating: paper, count: width)
      row[(center - 1)...(center + 1)] = [edge, hair, edge]
      var scan = Array(Array(repeating: row, count: width).joined())
      scan.withUnsafeMutableBufferPointer { TravelPortraitPreview.mask($0, width: width) }
      let blended: UInt32 = 0x7F39_2A1B
      for start in stride(from: 0, to: scan.count, by: width) {
        let middle = start + center
        #expect(scan[(middle - 1)...(middle + 1)] == [blended, hair, blended])
      }
    }

    @Test
    internal func detachedSpecksDisappearButDiagonalStrandsAndSkinRemain() {
      let side = 160
      let middle = side / 2
      let outline = side / 4
      let gap = middle * side + outline + 3
      let strand = middle * side + outline - 1
      let tip = strand - side - 1
      let speck = strand + side - 2
      let white = UInt32.max
      let hair: UInt32 = 0xFF20_2020
      let skin: UInt32 = 0xFFFC_D9C6
      var scan = [UInt32](repeating: white, count: side * side)
      for row in 0..<side {
        for column in outline..<(side - outline) { scan[row * side + column] = hair }
      }
      scan[gap] = white
      scan[gap + side] = skin
      scan[strand] = hair
      scan[tip] = hair
      scan[speck] = hair
      scan[middle * side + middle] = white
      let patch = outline / 2
      for row in patch..<(patch * 2) {
        for column in patch..<(outline - 1) { scan[row * side + column] = hair }
      }
      scan.withUnsafeMutableBufferPointer { TravelPortraitPreview.mask($0, width: side) }
      #expect(scan[gap] == 0 && scan[speck] == 0)
      #expect(scan[gap + side] == skin && scan[middle * side + middle] == white)
      #expect(scan[tip] == hair && scan[strand] == hair)
      #expect(scan[gap - 1] == hair && scan[gap + 1] == hair)
      for row in patch..<(patch * 2) {
        #expect(scan[(row * side)..<(row * side + outline)].allSatisfy { $0 == 0 })
      }
    }

    @Test
    internal func uncertainBackdropAndPreexistingTransparencyPreserveDetachedDetails() {
      let black: UInt32 = 0xFF00_0000
      let white = UInt32.max
      var tiny = [black, white, black]
      tiny.withUnsafeMutableBufferPointer { TravelPortraitPreview.mask($0, width: 3) }
      #expect(tiny == [black, 0, black])
      var transparent = [white, black, 0]
      transparent.withUnsafeMutableBufferPointer { TravelPortraitPreview.mask($0, width: 3) }
      #expect(transparent == [white, black, 0])
    }
  }
#endif

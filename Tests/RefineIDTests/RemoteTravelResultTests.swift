// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  @testable import CardCore
  import CryptoKit
  import Foundation
  import ImageIO
  import Observation
  import os
  import RappEngine
  import Testing
  import UniformTypeIdentifiers

  @testable import RefineIDTestHost

  @Suite
  internal struct RemoteTravelResultTests {
    internal static func jpeg(width: Int) throws -> Data {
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

    @Test
    @MainActor
    internal func firstScannerReportInvalidatesAnEmptyPresentation() throws {
      let key = Curve25519.KeyAgreement.PrivateKey()
      let pair = try PairRecordFixture.makePairRecord(
        localStaticPrivate: key.rawRepresentation,
        localStaticPublic: key.publicKey.rawRepresentation,
        localRole: .requester,
        remotePublicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
      let session = RappHeldRequesterSession(pair: pair) { _ in
        // Model the report on the main actor below without starting a transport.
      }
      session.state.withLock { $0.established = true }
      let registry = PersistentTokenRegistry.shared
      let previous = registry.holderCardStatus
      let priorSession = registry.holderSession
      let backoff = registry.fetchBackoff
      defer {
        registry.holderSession = priorSession
        registry.holderCardStatus = previous
        registry.fetchBackoff = backoff
      }
      registry.holderSession = session
      registry.holderCardStatus = nil
      let invalidated = OSAllocatedUnfairLock(initialState: false)
      let scanner = withObservationTracking {
        RemoteTravelScanner(.standalone)
      } onChange: {
        invalidated.withLock { $0 = true }
      }
      #expect(scanner == nil)
      let status = RappCardStatus(
        card: .absent, reader: .absent, signing: .unavailable, travel: true)
      session.state.withLock { $0.observe(status) }
      #expect(RemoteTravelScanner.currentBinding(in: registry, matching: nil) == nil)
      registry.holderCardStatus = status
      #expect(invalidated.withLock { $0 })
      let bound = try #require(RemoteTravelScanner.currentBinding(in: registry, matching: nil))
      #expect(session.cardBinding == nil)
      #expect(bound == session.travelBinding(for: nil))
      session.state.withLock { $0.finished = true }
      #expect(RemoteTravelScanner.currentBinding(in: registry, matching: nil) == nil)
    }

    #if REFINEID_LOCAL_CARD
      private func document(
        _ groups: [DataGroupNumber],
        inventory: [DataGroupNumber] = [.dg1, .dg2],
        face: TravelDocumentImage? = nil
      ) -> TravelDocumentData {
        let raw =
          "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
          + "L898902C36UTO7408122F1204159ZE184226B<<<<<10"
        return TravelDocumentData(
          mrzString: raw, parsedMrz: TravelDocumentMrz(rawMrz: raw), faceImage: face,
          signatureImage: nil, dg7Bytes: nil, dg11Bytes: nil, dg12Bytes: nil, sodBytes: nil,
          sodIntegrity: TravelDocumentIntegrity(
            algorithm: .sha256, matchedGroups: groups, mismatchedGroups: []),
          dataGroups: inventory, dg14Bytes: nil, dg15Bytes: nil,
          chipAuthentication: nil, activeAuthentication: nil)
      }

      @Test(arguments: [false, true])
      internal func checkedInventoryControlsLocalAndPairedActions(_ listed: Bool) throws {
        let inventory: [DataGroupNumber] = listed ? [.dg1, .dg2, .dg7] : [.dg1, .dg2]
        let source = document([.dg1], inventory: inventory)
        let local = TravelDocumentMedia(document: source)
        #expect(local.pending.contains(.portrait))
        #expect(local.pending.contains(.signature) == listed)
        let request = try #require(RappTravelRequest(fields: .details))
        let result = try TravelTransfer.project(source, for: request)
        #expect(result.signatureAvailability == (listed ? .available : .unavailable))
        #expect(result.portrait == nil && result.signature == nil)
        let remote = try #require(RemoteTravelResult(result))
        #expect(remote.media.pending == local.pending)
        #expect(remote.media.loaded.isEmpty)
        #expect(throws: CancellationError.self) {
          try TravelTransfer.project(document([], inventory: inventory), for: request)
        }
      }

      @Test
      internal func approvedFieldsRequireTheirOwnMatchingDigest() throws {
        let image = try Self.jpeg(width: 2)
        let request = try #require(RappTravelRequest(fields: .images))
        let encoded = try #require(TravelDocumentImage.extract(from: image))
        let result = try TravelTransfer.project(
          document([.dg1, .dg2], face: encoded), for: request)
        #expect(result.portrait == image)
        #expect(result.details.isEmpty && result.signature == nil)
        let all = try #require(RappTravelRequest(fields: .all))
        let projected = try TravelTransfer.project(document([.dg1, .dg2], face: encoded), for: all)
        #expect(projected.signatureAvailability == nil)
        let complete = try #require(RemoteTravelResult(projected))
        #expect(complete.media.pending.isEmpty)
        #expect(
          complete.details == [
            .surname: "ERIKSSON", .givenNames: "ANNA MARIA",
            .dateOfBirth: "1974-08-12", .sex: "F",
            .nationality: "UTO", .issuingCountry: "UTO", .documentType: "TD3",
            .documentNumber: "L898902C3", .dateOfExpiry: "2012-04-15",
          ])
        for field in RappTravelDetail.allCases {
          let only = try #require(RappTravelRequest(fields: field.selection))
          let selected = try TravelTransfer.project(document([.dg1], face: encoded), for: only)
          #expect(selected.details == projected.details.filter { $0.key == field })
          #expect(selected.portrait == nil && selected.signature == nil)
        }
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
    internal func localAndPairedDocumentOrderAgree() {
      let mapped = RappTravelDetail.documentOrder.map(TravelDocumentFields.local)
      #expect(mapped == TravelDocumentFields.documentOrder)
      #expect(Set(mapped) == Set(TravelDocumentFields.Field.allCases))
      #expect(Set(mapped).count == mapped.count)
      #expect(TravelDocumentFields.displayOrder == mapped.filter { $0 != .documentType })
    }

    @Test
    internal func documentCountriesAndEmptyGivenNamesUseWireValues() throws {
      let line = "P<D<<EXAMPLE".padding(toLength: 44, withPad: "<", startingAt: 0)
      let mrz = try #require(
        TravelDocumentMrz(rawMrz: line + "L898902C36D<<7408122F1204159ZE184226B<<<<<10"))
      let values = TravelDocumentFields.project(mrz, fields: .details)
      #expect(values[.surname] == "EXAMPLE")
      #expect(values[.givenNames] == nil)
      #expect(values[.nationality] == "DEU" && values[.issuingCountry] == "DEU")
      #expect(values[.personalNumber] == nil)
      let paired = try result(nil, values, nil, availability: .unavailable)
      #expect(paired.details == TravelDocumentFields.project(mrz))
      #expect(paired.details[.documentType] == "TD3")
    }

    @Test
    internal func eachImageRequestsOnlyItsBindingAndOneImage() {
      let required: RappTravelRequest.Fields = [
        RappTravelDetail.documentNumber.selection, RappTravelDetail.issuingCountry.selection,
        RappTravelDetail.documentType.selection,
      ]
      #expect(RemoteTravelResult.fields(for: nil) == .details)
      #expect(RemoteTravelResult.fields(for: .portrait) == required.union(.portrait))
      #expect(RemoteTravelResult.fields(for: .signature) == required.union(.signature))
    }

    private func result(
      _ item: TravelDocumentMedia.Item?,
      _ fields: [RappTravelDetail: String],
      _ data: Data?,
      availability: RappTravelResult.SignatureAvailability? = nil
    ) throws -> RemoteTravelResult {
      let request = try #require(RappTravelRequest(fields: RemoteTravelResult.fields(for: item)))
      let complete = try #require(
        RappTravelResult(
          request: request, portrait: item == .portrait ? data : nil,
          signature: item == .signature ? data : nil,
          signatureAvailability: availability, details: fields))
      return try #require(RemoteTravelResult(complete))
    }

    @Test
    internal func boundImagesAccumulateWithoutChangingDetails() throws {
      let details: [RappTravelDetail: String] = [
        .surname: "EXAMPLE", .givenNames: "ANNA", .dateOfBirth: "1974-08-12", .sex: "F",
        .nationality: "UTO", .issuingCountry: "UTO", .documentType: "TD3",
        .documentNumber: "L898902C3", .dateOfExpiry: "2012-04-15",
      ]
      let binding: [RappTravelDetail: String] = [
        .documentNumber: "L898902C3", .issuingCountry: "UTO", .documentType: "TD3",
      ]
      let face = try Self.jpeg(width: 2)
      let mark = try Self.jpeg(width: 3)
      let initial = try result(nil, details, nil, availability: .available)
      #expect(initial.media.pending == [.portrait, .signature])
      let photo = try result(.portrait, binding, face)
      let signature = try result(.signature, binding, mark)
      let without = try result(nil, details, nil, availability: .unavailable)
      let only = try #require(without.adding(photo, for: .portrait))
      #expect(only.media.pending.isEmpty && only.portrait?.bytes == face)
      #expect(only.adding(signature, for: .signature) == nil)
      let first = try #require(initial.adding(photo, for: .portrait))
      #expect(first.media.pending == [.signature])
      let both = try #require(first.adding(signature, for: .signature))
      #expect(both.details == initial.details)
      #expect(both.portrait?.bytes == face && both.signature?.bytes == mark)
      #expect(both.media.pending.isEmpty)
      #expect(initial.adding(photo, for: .signature) == nil)
      #expect(both.adding(photo, for: .portrait) == nil)
      let absent = try result(.signature, binding, nil)
      let single = try #require(first.adding(absent, for: .signature))
      #expect(single.media.pending.isEmpty && single.portrait?.bytes == face)
      let changes: [RappTravelDetail: String] = [
        .documentNumber: "OTHER", .issuingCountry: "FIN", .documentType: "TD1",
      ]
      for (key, value) in changes {
        var changed = binding
        changed[key] = value
        let swapped = try result(.signature, changed, mark)
        #expect(first.adding(swapped, for: .signature) == nil)
        #expect(first.portrait?.bytes == face && first.details == initial.details)
      }
    }

    @Test
    internal func oneImageCanBeRenderedAndCopiedWithoutAnother() throws {
      let face = try Self.jpeg(width: 2)
      let request = try #require(RappTravelRequest(fields: .images))
      let complete = try #require(
        RappTravelResult(
          request: request, portrait: face, signature: nil))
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
      let request = try #require(
        RappTravelRequest(fields: [.images, RappTravelDetail.surname.selection]))
      for mark in [invalid, oversized] {
        let wire = try #require(
          RappTravelResult(
            request: request, portrait: face, signature: mark,
            details: [.surname: "SPECIMEN"]))
        #expect(RemoteTravelResult(wire) == nil)
      }
    }
  }
#endif

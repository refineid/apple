// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// Validate every disclosed image before exposing any field to the view.
  internal struct RemoteTravelResult: Sendable, CustomReflectable {
    private static let binding: [RappTravelDetail] = [
      .documentNumber, .issuingCountry, .documentType,
    ]

    internal let details: [TravelDocumentFields.Field: String]
    internal private(set) var media: TravelDocumentMedia

    internal var portrait: TravelDocumentImage? { media.loaded[.portrait] }
    internal var signature: TravelDocumentImage? { media.loaded[.signature] }

    internal var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }

    internal init?(_ complete: RappTravelResult) {
      let face = complete.portrait.flatMap(Self.image)
      let mark = complete.signature.flatMap(Self.image)
      guard complete.portrait == nil || face != nil,
        complete.signature == nil || mark != nil
      else { return nil }
      details = complete.details.reduce(into: [:]) { values, entry in
        values[TravelDocumentFields.local(entry.key)] = entry.value
      }
      if let availability = complete.signatureAvailability {
        media = TravelDocumentMedia(
          pending: availability == .available ? [.portrait, .signature] : [.portrait])
      } else {
        media = TravelDocumentMedia(portrait: face, signature: mark)
      }
    }

    /// The follow-up asks consent for exactly one image and its document identifiers.
    internal static func fields(for item: TravelDocumentMedia.Item?) -> RappTravelRequest.Fields {
      guard let item else { return .details }
      var fields: RappTravelRequest.Fields = item == .portrait ? .portrait : .signature
      for field in binding { fields.formUnion(field.selection) }
      return fields
    }

    private static func image(_ bytes: Data) -> TravelDocumentImage? {
      guard let image = TravelDocumentImage.extract(from: bytes), image.bytes == bytes,
        TravelDocumentImageRenderer.decode(image) != nil
      else { return nil }
      return image
    }

    /// Keep the original display intact on an interrupted or mismatched read.
    internal func adding(_ response: Self, for item: TravelDocumentMedia.Item) -> Self? {
      guard media.pending.contains(item), response.details.count == Self.binding.count,
        response.media.loaded.keys.allSatisfy({ $0 == item }),
        item == .signature || response.portrait != nil
      else { return nil }
      for field in Self.binding {
        let key = TravelDocumentFields.local(field)
        guard let value = details[key], response.details[key] == value else { return nil }
      }
      var merged = self
      merged.media.receive(response.media.loaded[item], for: item)
      return merged
    }

  }
#endif

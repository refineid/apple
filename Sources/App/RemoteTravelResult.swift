// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// Validate every disclosed image before exposing any field to the view.
  internal struct RemoteTravelResult: Sendable, CustomReflectable {
    internal let name: String?
    internal let number: String?
    internal let portrait: TravelDocumentImage?
    internal let signature: TravelDocumentImage?

    internal var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }

    internal init?(_ complete: RappTravelResult) {
      let face = complete.portrait.flatMap(Self.image)
      let mark = complete.signature.flatMap(Self.image)
      guard complete.portrait == nil || face != nil,
        complete.signature == nil || mark != nil
      else { return nil }
      name = complete.holderName
      number = complete.documentNumber
      portrait = face
      signature = mark
    }

    private static func image(_ bytes: Data) -> TravelDocumentImage? {
      guard let image = TravelDocumentImage.extract(from: bytes), image.bytes == bytes,
        TravelDocumentImageRenderer.decode(image) != nil
      else { return nil }
      return image
    }
  }
#endif

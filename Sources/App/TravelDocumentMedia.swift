// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// The two independently loadable images on a travel document.
internal struct TravelDocumentMedia: Sendable {
  internal enum Item: CaseIterable, Sendable {
    case portrait
    case signature

    internal var selection: TravelDocumentSelection {
      self == .portrait ? .portrait : .signature
    }

    internal var group: DataGroupNumber { self == .portrait ? .dg2 : .dg7 }

    internal func image(in document: TravelDocumentData) -> TravelDocumentImage? {
      self == .portrait ? document.faceImage : document.signatureImage
    }
  }

  internal private(set) var pending: Set<Item>
  internal private(set) var loaded: [Item: TravelDocumentImage] = [:]

  /// No action is offered until the document inventory is known.
  internal init(pending: Set<Item>) {
    self.pending = pending
  }

  /// Image replies supply only the requested payloads, never a new inventory.
  internal init(portrait: TravelDocumentImage?, signature: TravelDocumentImage?) {
    pending = []
    loaded[.portrait] = portrait
    loaded[.signature] = signature
  }

  internal init(document: TravelDocumentData) {
    pending = Set(Item.allCases.filter { document.dataGroups.contains($0.group) })
    for item in Item.allCases {
      if let image = item.image(in: document) { receive(image, for: item) }
    }
  }

  internal mutating func receive(_ image: TravelDocumentImage?, for item: Item) {
    guard pending.remove(item) != nil else { return }
    loaded[item] = image
  }
}

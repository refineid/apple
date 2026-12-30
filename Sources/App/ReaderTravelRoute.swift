// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  /// Only a lone passport opens travel data directly.
  internal enum ReaderTravelRoute: Equatable {
    case menu([TravelTab])
    case passport(TravelTab)
    case unavailable

    internal var menuDocuments: [TravelTab] {
      guard case .menu(let tabs) = self else { return [] }
      return tabs
    }

    @MainActor
    internal init(registry: DocumentRegistry, offersNearField: Bool) {
      guard registry.hasReaderTravelDocument else {
        self = .unavailable
        return
      }
      let tabs = registry.insertions.values
        .compactMap { insertion in
          TravelTab.from(insertion: insertion, printedSerial: nil, documentNumber: nil)
        }
        .filter(\.supportsCanTravelDocument)
      if registry.insertions.count == 1, let tab = tabs.first,
        registry.singlePassport?.documentID == tab.documentID
      {
        self = .passport(tab)
      } else if offersNearField {
        // The iPhone card menu already covers mixed reader and antenna choices.
        self = .unavailable
      } else {
        self = .menu(TravelTab.ordered(tabs))
      }
    }
  }
#endif

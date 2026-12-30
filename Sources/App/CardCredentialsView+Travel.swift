// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// Choose a source when there is no document on home.
  internal struct TravelAction: View {
    internal let choice: CardCredentialsView.TravelChoice
    internal let open: (TravelHome.Source) -> Void

    internal var body: some View {
      Group {
        if case .readers(let tabs) = choice, tabs.count > 1 {
          Menu {
            ForEach(tabs, id: \.documentID) { tab in
              Button {
                open(.reader(tab))
              } label: {
                Text(verbatim: tab.slotName)
              }
            }
          } label: {
            label
          }
        } else {
          Button(action: select) { label }
        }
      }
      .accessibilityIdentifier("phoneTravelDocument")
    }

    private var label: some View {
      Label("Travel Document", systemImage: "figure.walk.suitcase.rolling")
    }

    private func select() {
      switch choice {
      case .readers(let tabs):
        if let tab = tabs.first { open(.reader(tab)) }
      #if REFINEID_REMOTE_CARD
        case .remote(let scanner):
          if scanner.isCurrent { open(.remote(RemoteTravelPresentation(scanner: scanner))) }
      #endif
      }
    }
  }

  extension CardCredentialsView {
    internal enum TravelChoice {
      case readers([TravelTab])
      #if REFINEID_REMOTE_CARD
        case remote(RemoteTravelScanner)
      #endif
    }

    /// Only a single eligible identity can supply the home document.
    internal var homeTravelIdentity: TravelIdentity? {
      let selected: TravelIdentity
      switch mode {
      case .readerIdentity:
        guard readerHolders.count == 1, let holder = readerHolders.first else { return nil }
        if case .reader(let tab, _) = holder.source {
          let tabs = ReaderTravelRoute(registry: .shared).menuDocuments
          guard tabs.count == 1, tabs.first?.documentID == tab.documentID else { return nil }
        }
        selected = holder
      case .identity(let name):
        selected = TravelIdentity.saved(name: name)
      default:
        return nil
      }
      return selected.canReadTravel ? selected : nil
    }

    /// Keep a way to start a standalone read when there is no document yet.
    internal var travelChoice: TravelChoice? {
      guard displayedDocument == nil else { return nil }
      guard !isDemonstration else { return nil }
      let tabs = ReaderTravelRoute(registry: .shared).menuDocuments
      if !tabs.isEmpty {
        // A named card on home owns its own certificate-bound read. Keep
        // the slot chooser when several documents are present.
        if hasReaderIdentity, DocumentRegistry.shared.insertions.count == 1 { return nil }
        return .readers(tabs)
      }
      guard !hasReaderIdentity, identityHolder == nil,
        DocumentRegistry.shared.bindings.isEmpty
      else { return nil }
      guard !offersNearField else { return nil }
      #if REFINEID_REMOTE_CARD
        if let holder = remoteModel.holder,
          let named = RemoteTravelScanner(.identity(holder: holder))
        {
          return .remote(named)
        }
        if let scanner = RemoteTravelScanner(.standalone) { return .remote(scanner) }
      #endif
      return nil
    }
  }

  extension TravelIdentity {
    @MainActor fileprivate var canReadTravel: Bool {
      if case .nameOnly = source { return false }
      if case .reader(let tab, _) = source, !tab.supportsCanTravelDocument { return false }
      return isCurrent
    }
  }

#endif

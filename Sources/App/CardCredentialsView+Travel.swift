// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// The same control opens a named identity, a reader or the paired phone.
  internal struct TravelAction: View {
    internal let choice: CardCredentialsView.TravelChoice?
    @Binding internal var panel: CardCredentialsView.HomePanel
    internal let open: (TravelHome.Source) -> Void
    @State private var displayed: TravelIdentityPresentation?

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
            .disabled(choice == nil)
        }
      }
      .accessibilityIdentifier("phoneTravelDocument")
      .travelPresentation(item: $displayed) { opening in
        TravelIdentityView(opening: opening)
      }
    }

    private var label: some View {
      Label("Travel Document", systemImage: "figure.walk.suitcase.rolling")
    }

    private func select() {
      switch choice {
      case .current:
        panel = .details
      case .identity(let selected):
        if selected.isCurrent { displayed = TravelIdentityPresentation(identity: selected) }
      case .local:
        open(.local)
      case .readers(let tabs):
        if let tab = tabs.first { open(.reader(tab)) }
      #if REFINEID_REMOTE_CARD
        case .remote(let scanner):
          if scanner.isCurrent { open(.remote(RemoteTravelPresentation(scanner: scanner))) }
      #endif
      case nil:
        break
      }
    }
  }

  extension CardCredentialsView {
    internal enum TravelChoice {
      case current
      case identity(TravelIdentity)
      case local
      case readers([TravelTab])
      #if REFINEID_REMOTE_CARD
        case remote(RemoteTravelScanner)
      #endif
    }

    /// The selected card takes precedence over an unrelated scanner.
    internal var travelChoice: TravelChoice? {
      if displayedDocument != nil { return .current }
      if hasReaderIdentity, readerHolders.count == 1, let selected = readerHolders.first,
        selected.canReadTravel
      {
        return .identity(selected)
      }
      if isDemonstration {
        let card = demoMode.state.card
        guard card.transport == .nearField, card.cardPresent, card.profile == .finnishCitizen
        else { return nil }
      }
      let tabs = ReaderTravelRoute(registry: .shared).menuDocuments
      if !tabs.isEmpty { return .readers(tabs) }
      if hasReaderIdentity || !DocumentRegistry.shared.bindings.isEmpty { return nil }
      if offersNearField {
        if let identityHolder {
          let saved = TravelIdentity.saved(name: identityHolder)
          return saved.canReadTravel ? .identity(saved) : nil
        }
        return .local
      }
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
      return isCurrent
    }
  }

#endif

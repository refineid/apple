// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

#if os(iOS)
  extension CardCredentialsView {
    // MARK: Nested Types

    private enum RemoteReaderLayout {
      static let tapTargetSide: CGFloat = 44
      static let forgetButtonGap: CGFloat = 4
    }

    private var remoteRow: RemoteCardModel.Row {
      let registry = PersistentTokenRegistry.shared
      return remoteModel.row(
        connectedPairID: registry.holderSessionOpen ? registry.holderSession?.pairID : nil,
        expiredReconnect: expiredReconnect,
        publication: publication)
    }

    private var publication: RemoteCardModel.Publication {
      let registry = PersistentTokenRegistry.shared
      if registry.identityOffer.rejectedLeaf != nil { return .rejected }
      return registry.fetchBackoff.needsDriverRestart ? .restart : .pending
    }

    @ViewBuilder internal var remoteReaderSection: some View {
      if case .holder(let name, let pair) = remoteRow {
        Section {
          remoteIdentityRow(holder: name, pair: pair)
        } header: {
          CompactSectionHeader(title: String(localized: "Identity"))
        }
      }
      if let request = PersistentTokenRegistry.shared.holderCardRequest {
        PhoneCardRequestLine(request: request)
      }
      remoteFailures
    }

    @ViewBuilder private var remoteFailures: some View {
      if case .failed(let failure) = pairingModel.phase {
        if failure.opensNetworkSettings {
          LocalNetworkNotice(message: failure.message)
        } else {
          Text(failure.message)
            .foregroundStyle(.secondary)
        }
      } else if PersistentTokenRegistry.shared.localNetworkDenied {
        LocalNetworkNotice(message: LocalNetworkSettings.deniedMessage)
      }
      if PersistentTokenRegistry.shared.identityOffer.rejectedLeaf != nil {
        Text(String(localized: "The remote card could not be read."))
          .foregroundStyle(.secondary)
      }
    }

    @ViewBuilder internal var remoteSetupAction: some View {
      let registry = PersistentTokenRegistry.shared
      switch pairingModel.phase {
      case .codeEntry, .failed:
        PairingCodeEntryField(model: pairingModel)

      case .connecting:
        phoneConnectionStatus

      case .idle, .offer, .paired:
        switch remoteRow {
        case .connecting
        where !registry.localNetworkDenied && registry.identityOffer.rejectedLeaf == nil:
          phoneConnectionStatus
        case .reopen:
          Text("Close and reopen RefineID on this iPad.")
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("reopenForRemoteIdentity")
        case .connected, .holder:
          EmptyView()
        case .replace:
          pairingAction(String(localized: "Pair another phone"))
        case .unnamed, .connecting:
          pairingAction(String(localized: "Pair a phone"))
        }
      }
      if let request = registry.holderCardRequest {
        PhoneCardRequestLine(request: request)
      }
      remoteFailures
    }

    private var phoneConnectionStatus: some View {
      Text("Connecting to the phone")
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("connectingPairedPhone")
    }

    /// Keep a single observer across the handoff from setup to a paired identity.
    internal var remoteReaderScreen: some View {
      ZStack {
        if case .holder = remoteRow {
          modeForm
        } else {
          setupActionsScreen
            .task(id: remoteModel.pairID) { [pairID = remoteModel.pairID] in
              expiredReconnect = nil
              guard let pairID else { return }
              let newPair: Data?
              if case .paired(let pair) = pairingModel.phase {
                newPair = pair.pairID
              } else {
                newPair = nil
              }
              try? await Task.sleep(for: remoteModel.connectionWait(justPaired: newPair))
              guard !Task.isCancelled else { return }
              expiredReconnect = pairID
            }
        }
      }
      .onChange(of: PersistentTokenRegistry.shared.phoneThatForgot, initial: true) { _, phone in
        if phone != nil, !remoteModel.hasPair {
          PersistentTokenRegistry.shared.phoneThatForgot = nil
          pairingModel.startCodeEntry()
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
      ) { _ in
        // Back from the settings: the code is offered afresh.
        if pairingModel.phase == .failed(.localNetworkDenied) {
          pairingModel.startCodeEntry()
        }
      }
    }

    private func pairingAction(_ title: String) -> some View {
      Button {
        pairingModel.startCodeEntry()
      } label: {
        SetupActionLabel(title: title, systemImage: "iphone")
      }
      .accessibilityIdentifier("connectRemoteReader")
    }

    private func remoteIdentityRow(holder: String, pair: PersistentTokenPairing) -> some View {
      HStack {
        if let scanner = RemoteTravelScanner(holder: holder) {
          RemoteTravelLink(scanner: scanner) {
            MenuRow(holder, systemImage: "person.fill.checkmark", tint: .accentColor) {
              DisclosureChevron()
            }
          }
          .accessibilityIdentifier("remoteCardHolder")
        } else {
          PersonRowLabel.cardIcon(systemName: "person.fill.checkmark", lit: true)
          Text(holder)
            .textSelection(.enabled)
            .accessibilityIdentifier("remoteCardHolder")
          Spacer(minLength: RemoteReaderLayout.forgetButtonGap)
        }
        Button(role: .destructive) {
          pairingModel.cancel()
          Task { await pairingModel.forget(pairID: pair.pairID) }
        } label: {
          Image(systemName: "minus.circle")
            .font(.title3)
            .foregroundStyle(.red)
        }
        .buttonStyle(.borderless)
        .frame(
          width: RemoteReaderLayout.tapTargetSide,
          height: RemoteReaderLayout.tapTargetSide
        )
        .contentShape(Rectangle())
        .accessibilityLabel(Text("Forget identity"))
        .accessibilityIdentifier("forgetRemoteIdentity")
      }
    }
  }
#else
  extension CardCredentialsView {
    internal var remoteReaderSection: some View {
      EmptyView()
    }
  }
#endif

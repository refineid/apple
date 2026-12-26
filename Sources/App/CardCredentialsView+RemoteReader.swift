// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

#if os(iOS)
  extension CardCredentialsView {
    // MARK: Nested Types

    private enum RemoteReaderLayout {
      static let reconnectSeconds = 3
      static let tapTargetSide: CGFloat = 44
      static let forgetButtonGap: CGFloat = 4
    }

    @ViewBuilder private var remoteActionContent: some View {
      switch pairingModel.phase {
      case .codeEntry, .connecting, .failed:
        PairingCodeEntryField(model: pairingModel)

      case .idle, .offer, .paired:
        if showRemotePairingAction {
          Button(String(localized: "Pair a phone")) {
            pairingModel.startCodeEntry()
          }
          .accessibilityIdentifier("connectRemoteReader")
        }
      }
    }

    @ViewBuilder internal var remoteReaderSection: some View {
      let registry = PersistentTokenRegistry.shared
      let request = registry.holderCardRequest
      let row = remoteModel.row(
        hasCardRequest: request != nil, phoneJustPaired: registry.phoneJustPaired)
      switch row {
      case .holder(let name, let pair):
        Section {
          remoteIdentityRow(holder: name, pair: pair)
        } header: {
          CompactSectionHeader(title: String(localized: "Identity"))
        }

      case .connecting(let phone):
        HStack {
          ProgressView()
            .controlSize(.small)
          Text("Connecting to \(phone)…")
            .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("connectingPairedPhone")

      case .unnamed:
        remoteActionContent
      }
      if let request {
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
      switch pairingModel.phase {
      case .codeEntry, .connecting, .failed:
        PairingCodeEntryField(model: pairingModel)

      case .idle, .offer, .paired:
        Button {
          pairingModel.startCodeEntry()
        } label: {
          SetupActionLabel(title: String(localized: "Pair a phone"), systemImage: "iphone")
        }
        .accessibilityIdentifier("connectRemoteReader")
      }
      remoteFailures
    }

    /// Keep a single observer across the handoff from setup to a paired identity.
    internal var remoteReaderScreen: some View {
      ZStack {
        if remoteModel.hasPair {
          modeForm
            .task(id: remoteModel.holder == nil) {
              // Give a saved pairing time to reconnect before offering to replace it.
              // Names, card requests and failures appear as soon as they arrive.
              showRemotePairingAction = false
              guard remoteModel.holder == nil else { return }
              try? await Task.sleep(for: .seconds(RemoteReaderLayout.reconnectSeconds))
              guard !Task.isCancelled else { return }
              showRemotePairingAction = true
            }
        } else {
          setupActionsScreen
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

    private func remoteIdentityRow(holder: String, pair: PersistentTokenPairing) -> some View {
      HStack {
        PersonRowLabel.cardIcon(systemName: "person.fill.checkmark", lit: true)
        Text(holder)
          .textSelection(.enabled)
          .accessibilityIdentifier("remoteCardHolder")
        Spacer(minLength: RemoteReaderLayout.forgetButtonGap)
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

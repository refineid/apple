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
      static let inset: CGFloat = 16
    }

    @ViewBuilder private var remoteActionContent: some View {
      switch pairingModel.phase {
      case .codeEntry, .connecting, .failed:
        PairingCodeEntryField(model: pairingModel)

      case .idle, .offer, .paired:
        Button(String(localized: "Connect")) {
          withAnimation {
            pairingModel.startCodeEntry()
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("connectRemoteReader")
      }
    }

    @ViewBuilder private var remoteIdentityRow: some View {
      if case .identity(let holder) = remoteModel.phase,
        PersistentTokenRegistry.shared.holderLine != nil
      {
        HStack {
          PersonRowLabel.cardIcon(systemName: "person.fill.checkmark", lit: true)
          Text(holder)
            .textSelection(.enabled)
            .accessibilityIdentifier("remoteCardHolder")
          Spacer(minLength: RemoteReaderLayout.forgetButtonGap)
          Button(role: .destructive) {
            withAnimation {
              pairingModel.cancel()
              remoteModel.forget()
            }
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
      } else if let phone = Self.connectingPhoneName(
        holderLine: PersistentTokenRegistry.shared.holderLine,
        hasCardRequest: PersistentTokenRegistry.shared.holderCardRequest != nil,
        phoneJustPaired: PersistentTokenRegistry.shared.phoneJustPaired
      ) {
        HStack {
          PersonRowLabel(configured: false)
          Spacer(minLength: RemoteReaderLayout.forgetButtonGap)
          HStack {
            ProgressView()
              .controlSize(.small)
            Text("Connecting to \(phone)…")
              .foregroundStyle(.secondary)
          }
          .accessibilityIdentifier("connectingPairedPhone")
        }
      } else {
        LabeledContent {
          remoteActionContent
        } label: {
          PersonRowLabel(configured: false)
        }
      }
    }

    internal var remoteReaderSection: some View {
      Section {
        remoteIdentityRow
        // The paired phone holds no card: ask for it the way its reader
        // allows (RAPP v26.12.25 §8.4 item 6).
        if let request = PersistentTokenRegistry.shared.holderCardRequest {
          PhoneCardRequestLine(request: request)
        }
        remoteFailures
      } header: {
        CompactSectionHeader(title: String(localized: "Identity"))
      }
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
      if remoteModel.phase == .failed {
        Text(remoteModel.failureText ?? String(localized: "The remote card could not be read."))
          .foregroundStyle(.secondary)
      }
    }

    @ViewBuilder internal var remoteSetupAction: some View {
      switch pairingModel.phase {
      case .codeEntry, .connecting, .failed:
        VStack(spacing: RemoteReaderLayout.inset) {
          Text("Enter the code shown on your other device to connect.")
            .multilineTextAlignment(.center)
          PairingCodeEntryField(model: pairingModel)
            .disabled(pairingModel.phase == .connecting)
          Button("Cancel", role: .cancel) {
            pairingModel.cancel()
          }
          .accessibilityIdentifier("cancelRemotePairing")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, RemoteReaderLayout.inset)
        .background(
          Color(.secondarySystemGroupedBackground),
          in: RoundedRectangle(cornerRadius: RemoteReaderLayout.inset))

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
        } else {
          setupActionsScreen
        }
      }
      .onChange(of: remoteModel.needsFreshPairing, initial: true) { _, needsFresh in
        if needsFresh {
          remoteModel.acknowledgeFreshPairing()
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
      .onReceive(pairingModel.$phase) { phase in
        if case .paired = phase {
          remoteModel.refreshThenConnect()
        }
      }
    }

    /// The paired phone's name while the iPad is connecting after pairing
    /// (RAPP v26.12.25 §4.7), nil once an identity or card request is shown.
    nonisolated internal static func connectingPhoneName(
      holderLine: String?,
      hasCardRequest: Bool,
      phoneJustPaired: String?
    ) -> String? {
      guard holderLine == nil, !hasCardRequest else { return nil }
      return phoneJustPaired
    }
  }
#else
  extension CardCredentialsView {
    internal var remoteReaderSection: some View {
      EmptyView()
    }
  }
#endif

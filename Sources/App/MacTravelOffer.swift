// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_REMOTE_CARD && REFINEID_LOCAL_CARD
  import CardCore
  import RappEngine
  import SwiftUI

  internal struct MacTravelOffer: View {
    private struct Pairing: View {
      let passport: MacTravelServer.Passport
      let server: MacTravelServer
      @ObservedObject var pairing: RappPairingModel

      var body: some View {
        VStack {
          if case .offer(let code) = pairing.phase {
            HStack {
              Text("Pairing code")
              Spacer()
              Text(verbatim: RappPairingCode.formatted(code))
                .font(.title2.monospaced())
                .privacySensitive()
              Button("Cancel") { server.stop() }
            }
          } else {
            HStack {
              Text("Passport reader")
              Spacer()
              menu
            }
            if case .failed(let reason) = pairing.phase {
              Text(verbatim: reason.message).foregroundStyle(.secondary)
            }
          }
        }
        .onChange(of: pairing.phase) { _, next in
          if case .paired(let peer) = next { server.serve(peer.pairID) }
        }
      }

      private var menu: some View {
        Menu("Offer to…") {
          ForEach(pairing.pairs, id: \.pairID) { pair in
            Button {
              server.begin(passport, pairID: pair.pairID)
            } label: {
              Text(verbatim: pair.peerDisplayName)
            }
          }
          Button("Pair") { server.begin(passport, pairID: nil) }
          if !pairing.pairs.isEmpty {
            Divider()
            Menu("Forget") {
              ForEach(pairing.pairs, id: \.pairID) { pair in
                Button(role: .destructive) {
                  server.forget(pair.pairID)
                } label: {
                  Text(verbatim: pair.peerDisplayName)
                }
              }
            }
          }
        }
        .fixedSize()
        .accessibilityIdentifier("offerPassport")
      }
    }

    internal let passport: MacTravelServer.Passport
    @ObservedObject internal var server: MacTravelServer
    @Environment(\.scenePhase)
    private var phase

    internal var body: some View {
      Section {
        if let device = server.device {
          HStack {
            Text("Passport reader")
            Spacer()
            Text(verbatim: device)
            Button("Stop") { server.stop() }
          }
        } else {
          Pairing(passport: passport, server: server, pairing: server.pairing)
          if server.failed {
            Text("Pairing failed").foregroundStyle(.secondary)
          }
        }
      }
      .onAppear { server.pairing.refresh() }
      .onDisappear { server.stop() }
      .onChange(of: phase) { _, next in
        if next != .active { server.stop() }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
      ) { _ in
        server.stop()
      }
      .onReceive(
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
      ) { _ in
        server.stopIfHidden()
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) {
        event in
        if let window = event.object as? NSWindow, server.owns(window) { server.stop() }
      }
      .modifier(TravelDisclosurePresenter())
    }
  }
#endif

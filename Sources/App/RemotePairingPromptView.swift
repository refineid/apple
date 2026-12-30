// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_REMOTE_CARD

  import CardCore
  import SwiftUI

  internal struct RemotePairingPromptView: View {
    @StateObject private var model = RappPairingModel()
    @State private var codeEntry = ""
    private let title = String(localized: "Phone pairing code")

    internal var body: some View {
      VStack(spacing: StatusView.readySpacing) {
        codeField
        if let failure {
          if failure.opensNetworkSettings {
            LocalNetworkNotice(message: failure.message)
          } else {
            Text(failure.message)
              .foregroundStyle(.red)
              .multilineTextAlignment(.center)
          }
        }
      }
      .accessibilityElement(children: .contain)
      .announcesOutcome(failure?.message)
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in
        // Back from System Settings: the code is offered afresh.
        if model.phase == .failed(.localNetworkDenied) {
          codeEntry = ""
          model.startCodeEntry()
        }
      }
      .onDisappear {
        // Turning remote use off, or a card in this Mac's reader
        // suspending it, ends a code being tried: its browse stops with
        // it, and the typed code goes with this view (hierarchy
        // specification §5.2, CC-102).
        if !RemoteUseAvailability.isAvailable {
          model.interruptSearch()
        }
      }
    }

    private var codeField: some View {
      HStack {
        CodeBoxesField(
          label: title,
          identifier: "pairingCodeField",
          caption: "\(title):",
          length: RappPairingCode.codeLength,
          groupSize: RappPairingCode.groupSize,
          text: $codeEntry,
          refused: .constant(failure == .codeNotAccepted),
          filter: Self.limitedCode,
          onComplete: { code in model.acceptPairingCode(code) },
          onSubmit: { model.acceptPairingCode(codeEntry) }
        )
        .disabled(model.phase == .connecting)
        .onValueChange(of: codeEntry) { _ in
          if case .failed = model.phase {
            model.startCodeEntry()
          }
        }
        if model.phase == .connecting {
          ProgressView()
            .controlSize(.small)
            .accessibilityLabel(Text(String(localized: "Connecting to the phone")))
        }
      }
    }

    private var failure: RappPairingModel.Failure? {
      if case .failed(let failure) = model.phase {
        return failure
      }
      return nil
    }

    /// Keeps what was typed to the characters a pairing code can hold.
    ///
    /// Typed input is canonicalized the way the code is compared, so a
    /// lowercase letter becomes the capital the phone shows, and anything
    /// outside the alphabet, the excluded letters among it, is dropped.
    /// Each character is canonicalized alone, because one stray character
    /// empties the canonical form of the whole string.
    nonisolated internal static func limitedCode(_ typed: String) -> String {
      String(
        typed.map { RappPairingCode.normalize(String($0)) }
          .joined()
          .prefix(RappPairingCode.codeLength))
    }
  }

#endif

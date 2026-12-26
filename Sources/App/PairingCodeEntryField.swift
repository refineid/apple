// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD

  import CardCore
  import SwiftUI

  /// Where the requester types the code its phone shows.
  ///
  /// The field groups the code `XX XX XX` as the phone does, and a complete
  /// code starts pairing at once.
  internal struct PairingCodeEntryField: View {
    @ObservedObject internal var model: RappPairingModel
    @State private var code = ""

    internal var body: some View {
      Group {
        if model.phase == .connecting {
          ProgressView()
            .accessibilityLabel(Text(String(localized: "Connecting to the phone")))
        } else {
          CodeBoxesField(
            label: String(localized: "Pairing code"),
            identifier: "pairingCodeEntry",
            caption: nil,
            length: RappPairingCode.codeLength,
            groupSize: RappPairingCode.groupSize,
            text: $code,
            refused: .constant(false),
            filter: Self.limitedCode,
            onComplete: { model.acceptPairingCode($0) }
          )
        }
      }
      .onValueChange(of: model.phase) { phase in
        if case .failed = phase { code = "" }
      }
      .onValueChange(of: code) { typed in
        if case .failed = model.phase, !typed.isEmpty { model.startCodeEntry() }
      }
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

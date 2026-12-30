// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_REMOTE_CARD

  import CardCore
  import SwiftUI

  /// Where the requester types the code its phone shows.
  ///
  /// The field groups the code `XX XX XX` as the phone does, and a complete
  /// code starts pairing at once.
  internal struct PairingCodeEntryField: View {
    private static let inset: CGFloat = 12
    private static let cornerRadius: CGFloat = 24

    @ObservedObject internal var model: RappPairingModel
    @State private var code = ""

    internal var body: some View {
      VStack(spacing: Self.inset) {
        Text("Pairing code")
          .font(.headline)
          .accessibilityAddTraits(.isHeader)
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
        .padding(Self.inset)
        .glassEffect(in: .rect(cornerRadius: Self.cornerRadius))
      }
      .onValueChange(of: model.phase) { phase in
        if case .failed = phase { code = "" }
      }
      .onValueChange(of: code) { typed in
        if case .failed = model.phase, !typed.isEmpty { model.startCodeEntry() }
      }
    }

    /// Reject a paste with surrounding prose or extra characters before
    /// the boxes can submit a prefix.
    nonisolated internal static func limitedCode(_ typed: String) -> String {
      let maximumInputBytes = 64
      guard typed.utf8.prefix(maximumInputBytes + 1).count <= maximumInputBytes else { return "" }
      let normalized = RappPairingCode.normalize(typed)
      return normalized.count <= RappPairingCode.codeLength ? normalized : ""
    }
  }
#endif

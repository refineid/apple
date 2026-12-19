// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_CONTACTLESS

  import CardCore
  import SwiftUI

  /// Prompt shown directly in the Mac status window when a biometric passport
  /// rests on the NFC reader.
  ///
  /// Matches the six-box CAN entry of ``SealedCardSection``: typing the sixth
  /// digit reads the passport immediately and opens ``TravelDocumentWindow``
  /// with the holder's portrait, signature, and personal details.
  internal struct PassportCardSection: View {
    @Environment(\.openWindow)
    private var openWindow

    @State private var number = ""
    @State private var refused = false
    @State private var isReading = false
    @State private var errorMessage: String?

    internal var body: some View {
      Section {
        if isReading {
          HStack {
            ProgressView()
              .controlSize(.small)
            Spacer()
          }
        } else {
          CodeBoxesField(
            label: String(localized: "Card Access Number (CAN)"),
            identifier: "passportCardAccessNumber",
            caption: "CAN",
            length: CardAccessNumber.digitCount,
            groupSize: nil,
            text: $number,
            refused: $refused,
            filter: LimitedDigits.cardAccessNumber,
            onComplete: submit
          )
          if let errorMessage {
            CredentialOutcomeText(message: errorMessage, tone: .failure)
          }
        }
      }
    }

    private func submit(_ digits: String) {
      guard !isReading, let can = CardAccessNumber(digits: digits) else { return }
      isReading = true
      refused = false
      errorMessage = nil

      Task {
        do {
          let result = try await TravelDocumentReader.read(accessNumber: can)
          TravelDocumentModel.shared.present(result)
          number = ""
          isReading = false
          openWindow(id: TravelDocumentWindow.windowID)
        } catch TravelDocumentReader.ReadError.accessKeyRejected {
          number = ""
          refused = true
          isReading = false
        } catch {
          number = ""
          errorMessage = error.localizedDescription
          isReading = false
        }
      }
    }
  }

#endif

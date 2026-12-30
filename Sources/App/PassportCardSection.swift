// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_CONTACTLESS

  import CardCore
  import SwiftUI

  /// Prompt shown directly in the Mac status window when a biometric passport
  /// rests on the NFC reader.
  ///
  /// Matches the six-box CAN entry of ``SealedCardSection``: typing the sixth
  /// digit reads the passport, opens ``TravelDocumentWindow``, and then shows
  /// only the holder's name while the passport remains on the reader (no
  /// signing, PIN management, or remote access).
  internal struct PassportCardSection: View {
    private enum Layout {
      static let spinnerSpacing: CGFloat = 8
    }

    @Environment(TravelDocumentWindow.Selection.self)
    private var travel
    @Environment(\.openWindow)
    private var openWindow
    @Environment(\.scenePhase)
    private var phase

    @State private var number = ""
    @State private var refused = false
    @State private var attempt: UUID?
    @State private var percentage: Int?
    @State private var readTask: Task<Void, Never>?
    @State private var holderName: String?
    @State private var errorMessage: String?

    internal var body: some View {
      Group {
        if attempt != nil {
          HStack(spacing: Layout.spinnerSpacing) {
            Text(String(localized: "Reading passport…"))
              .foregroundStyle(.secondary)
            Text(verbatim: NearFieldMeter.count(percentage ?? 0)).monospacedDigit()
            Spacer()
          }
        } else if let holderName {
          Text(holderName)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let registry = DocumentRegistry.readersForDisplay,
          let passport = registry.singlePassport,
          registry.attachment(for: passport)?.accessNumber != nil
        {
          Button("Travel Document") { travel.openLocal(openWindow) }
            .buttonStyle(.plain)
        } else {
          canPrompt
        }
      }
      .privacySensitive()
      .onDisappear(perform: clear)
      .onChange(of: phase) { _, next in
        if next != .active { clear() }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
      ) { _ in
        clear()
      }
      .onChange(of: DocumentRegistry.readersForDisplay?.singlePassport?.documentID) { _, _ in
        clear()
      }
    }

    @ViewBuilder private var canPrompt: some View {
      CodeBoxesField(
        label: String(localized: "Card Access Number (CAN)"),
        identifier: "passportCardAccessNumber",
        caption: "CAN",
        length: CardAccessNumber.digitCount,
        groupSize: nil,
        concealed: true,
        text: $number,
        refused: $refused,
        filter: LimitedDigits.cardAccessNumber,
        onComplete: submit
      )
      if let errorMessage {
        CredentialOutcomeText(message: errorMessage, tone: .failure)
      }
    }

    private static func displayName(from document: TravelDocumentData) -> String {
      guard let mrz = document.parsedMrz else {
        return String(localized: "Passport")
      }
      let parts = [mrz.surname, mrz.givenNames].filter { !$0.isEmpty }
      return parts.isEmpty ? String(localized: "Passport") : parts.joined(separator: " ")
    }

    private func clear() {
      attempt = nil
      readTask?.cancel()
      readTask = nil
      percentage = nil
      holderName = nil
      number = ""
      refused = false
      errorMessage = nil
    }

    private func current(_ token: UUID, document: DocumentID) -> Bool {
      attempt == token && !Task.isCancelled && phase == .active && NSApp.isActive
        && DocumentRegistry.readersForDisplay?.singlePassport?.documentID == document
    }

    private func submit(_ digits: String) {
      guard attempt == nil, phase == .active, NSApp.isActive,
        let can = CardAccessNumber(digits: digits)
      else { return }
      guard let passport = DocumentRegistry.readersForDisplay?.singlePassport else { return }
      let session = TravelDocumentModel.shared.lifetime
      let token = UUID()
      attempt = token
      number = ""
      refused = false
      errorMessage = nil

      percentage = nil
      readTask = Task { await read(passport, access: can, session: session, token: token) }
    }

    private func read(
      _ passport: LocalInsertion, access can: CardAccessNumber, session: UUID, token: UUID
    ) async {
      defer {
        if attempt == token {
          readTask = nil
          attempt = nil
          percentage = nil
        }
      }
      guard current(token, document: passport.documentID) else { return }
      do {
        let result = try await TravelDocumentReader.read(
          accessNumber: can,
          target: .init(
            source: .readerSlot(passport.slotName, passport.documentID), pairedRoute: nil),
          payload: .details, expectedCertificate: nil
        ) { event in
          Task { @MainActor in
            if current(token, document: passport.documentID),
              (percentage ?? -1) < event.percentage
            {
              percentage = event.percentage
            }
          }
        }
        guard current(token, document: passport.documentID) else { return }
        guard TravelDocumentModel.shared.lifetime == session,
          TravelDocumentModel.shared.present(result, access: can)
        else {
          throw TravelDocumentReader.ReadError.noCardPresent
        }
        holderName = Self.displayName(from: result.document)
        travel.openLocal(openWindow)
      } catch TravelDocumentReader.ReadError.accessKeyRejected {
        guard current(token, document: passport.documentID) else { return }
        refused = true
      } catch {
        guard current(token, document: passport.documentID) else { return }
        errorMessage = error.localizedDescription
      }
    }
  }

#endif

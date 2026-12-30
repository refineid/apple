// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && FEATURE_DOCUMENT_VERIFICATION

  import CardCore
  import SwiftUI
  import UniformTypeIdentifiers

  /// Verifies a chosen signed PDF and reports each signature's facts.
  internal struct VerifyDocumentView: View {
    internal static let supportedDocumentTypes: [UTType] = {
      var types: [UTType] = [.pdf]
      if let asice = UTType("org.etsi.asic-e") {
        types.append(asice)
      }
      if let bdoc = UTType("ee.ria.bdoc") {
        types.append(bdoc)
      }
      for ext in ["asice", "sce", "bdoc", "p7m", "p7s"] {
        if let type = UTType(filenameExtension: ext, conformingTo: .data), !types.contains(type) {
          types.append(type)
        }
      }
      return types
    }()

    @StateObject private var model = VerifyDocumentModel()
    @ObservedObject private var trustedLists = TrustedListStore.shared
    @Environment(\.dismiss)
    private var dismiss
    @State private var startedSelection = false
    @State private var importing = false
    @State private var importingDetachedContent = false

    internal var body: some View {
      Form {
        switch model.phase {
        case .idle:
          chooseSection

        case .verifying:
          Section {
            ProgressView(text("verify.progress", "Verifying"))
              .frame(maxWidth: .infinity)
          }

        case .needsDetachedContent:
          detachedSection
          chooseSection

        case .report(let rows, _):
          reportSections(rows)

        case .failed(let message):
          Section {
            CredentialOutcomeText(message: message, tone: .failure)
          }
          chooseSection
        }
        if startedVerification {
          VerifyTrustedListsSection(trustedLists: trustedLists)
        }
      }
      .navigationTitle(text("verify.title", "Verify"))
      .navigationBarTitleDisplayMode(.inline)
      .onAppear {
        guard !startedSelection else { return }
        startedSelection = true
        importing = true
      }
      .task(id: startedVerification) {
        if startedVerification { await trustedLists.refreshIfNeeded() }
      }
      .fileImporter(
        isPresented: $importing,
        allowedContentTypes: Self.supportedDocumentTypes,
        allowsMultipleSelection: false,
        onCompletion: { result in
          if case .success(let urls) = result, let url = urls.first {
            model.verify(url: url)
          } else {
            model.reset()
            model.phase = .failed(text("verify.errorUnreadable", "The document could not be read."))
          }
        },
        onCancellation: { if !startedVerification { dismiss() } }
      )
      .fileImporter(
        isPresented: $importingDetachedContent,
        allowedContentTypes: [.item]
      ) { result in
        if case .success(let url) = result {
          model.attachDetachedContent(url: url)
        }
      }
    }

    private var startedVerification: Bool {
      if case .idle = model.phase { return false }
      return true
    }

    private var detachedSection: some View {
      Section {
        Text(VerifyDocumentModel.detachedContentRequiredMessage)
          .foregroundStyle(.secondary)
        Button(
          text("verify.chooseSignedContent", "Choose signed file…"),
          systemImage: CardCredentialsView.verificationSymbolName
        ) {
          importingDetachedContent = true
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("verifyChooseDetachedContent")
      }
    }

    private var chooseSection: some View {
      Section {
        Button(
          text("verify.choose", "Choose a signed document"),
          systemImage: CardCredentialsView.verificationSymbolName
        ) {
          importing = true
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("verifyChooseDocument")
      }
    }

    @ViewBuilder
    private func reportSections(
      _ rows: [VerifyDocumentModel.SignatureRow]
    ) -> some View {
      Section {
        VerifyDocumentRow(indicator: nil) {
          Text(text("signing.document", "Document"))
        } value: {
          Text(model.documentName)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      ForEach(rows, id: \.rowIndex) { row in
        VerifySignatureSection(entry: row.entry, checking: row.checking)
      }
      Section {
        Button(
          text("verify.another", "Verify another document"),
          systemImage: CardCredentialsView.verificationSymbolName
        ) {
          importing = true
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("verifyAnotherDocument")
      }
    }

    private func text(
      _ key: StaticString,
      _ fallback: String.LocalizationValue
    ) -> String {
      VerifyText.text(key, fallback)
    }
  }

#endif

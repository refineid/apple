// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if os(macOS) && FEATURE_DOCUMENT_VERIFICATION

  import AppKit
  import CardCore
  import SwiftUI

  /// One document's name and what its verification found.
  internal struct VerifiedDocumentSections: View {
    private static let detachedSpacing: CGFloat = 8

    internal let name: String
    @ObservedObject internal var model: VerifyDocumentModel

    internal var body: some View {
      Section {
        VerifyDocumentRow(indicator: nil) {
          Text(VerifyText.text("signing.document", "Document"))
        } value: {
          Text(name)
            .fixedSize(horizontal: false, vertical: true)
        }
        switch model.phase {
        case .idle, .verifying:
          ProgressView(VerifyText.text("verify.progress", "Verifying"))
            .frame(maxWidth: .infinity)

        case .needsDetachedContent:
          VStack(alignment: .leading, spacing: Self.detachedSpacing) {
            Text(VerifyDocumentModel.detachedContentRequiredMessage)
              .foregroundStyle(.secondary)
            Button(VerifyText.text("verify.chooseSignedContent", "Choose signed file…")) {
              chooseDetachedContent()
            }
            .accessibilityIdentifier("verifyChooseDetachedContent")
          }

        case .report:
          EmptyView()

        case .failed(let message):
          CredentialOutcomeText(message: message, tone: .failure)
            .accessibilityIdentifier("verifyOutcome")
        }
      }
      if case .report(let rows, _) = model.phase {
        ForEach(rows, id: \.rowIndex) { row in
          VerifySignatureSection(entry: row.entry, checking: row.checking)
        }
      }
    }

    private func chooseDetachedContent() {
      let panel = NSOpenPanel()
      panel.allowsMultipleSelection = false
      panel.canChooseDirectories = false
      if panel.runModal() == .OK, let url = panel.url {
        model.attachDetachedContent(url: url)
      }
    }
  }

#endif

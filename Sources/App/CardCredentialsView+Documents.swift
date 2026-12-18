// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI
  import UniformTypeIdentifiers

  extension CardCredentialsView {
    @ViewBuilder internal var documentImportError: some View {
      if let documentImportFailure {
        CredentialOutcomeText(message: documentImportFailure, tone: .failure)
      }
    }

    internal var documentTypes: [UTType] {
      switch documentAction {
      case .sign:
        [.item]
      #if FEATURE_DOCUMENT_VERIFICATION
        case .verify:
          VerifyDocumentView.supportedDocumentTypes
      #endif
      }
    }

    internal func chooseDocument(_ action: DocumentAction) {
      documentImportFailure = nil
      if action == .sign, demoMode.isActive, demoMode.state.device.pendingSigningRequest {
        openSigningReview([])
        return
      }
      documentAction = action
      choosingDocument = true
    }

    internal func selectedDocuments(_ result: Result<[URL], Error>) {
      guard case .success(let urls) = result else {
        documentImportFailure = String(
          localized: "error.import", defaultValue: "The selected documents could not be read.",
          table: "DocumentSigning")
        return
      }
      guard let first = urls.first else { return }
      switch documentAction {
      case .sign:
        openSigningReview(urls)
      #if FEATURE_DOCUMENT_VERIFICATION
        case .verify:
          documentRoute = .verifyDocuments(first)
      #endif
      }
    }

    private func openSigningReview(_ urls: [URL]) {
      if mode == .setup {
        documentRoute = .signDocuments(urls)
      } else {
        synchronizeIdentityState()
        signingURLs = urls
        transition(.openDocumentSigning)
      }
    }
  }
#endif

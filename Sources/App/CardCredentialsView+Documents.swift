// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  extension CardCredentialsView {
    /// Each destination owns its file picker, selection and errors.
    internal func chooseDocument(_ action: DocumentAction) {
      switch action {
      case .sign:
        if mode == .setup {
          documentRoute = .signDocuments
        } else {
          synchronizeIdentityState()
          transition(.openDocumentSigning)
        }
      #if FEATURE_DOCUMENT_VERIFICATION
        case .verify:
          documentRoute = .verifyDocuments
      #endif
      }
    }
  }
#endif

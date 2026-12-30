// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  extension CardCredentialsView {
    internal var canSignFromHome: Bool {
      guard !DocumentRegistry.shared.awaitingReaderPublication else { return false }
      if hasReaderIdentity, readerHolders.count != 1 { return false }
      return displayedDocument == nil && !activationPending && signingAvailable
        && !signingBlockedByInitialPin2
    }

    internal func openHomeCard() {
      if activationPending {
        transition(.openKnownActivation)
      } else if mode == .setup {
        clearEntries()
        presentedRoute = .setupCard(correcting: false)
      }
    }

    /// Each destination owns its file picker, selection and errors.
    internal func chooseDocument(_ action: DocumentAction) {
      switch action {
      case .sign:
        guard canSignFromHome else { return }
        synchronizeIdentityState()
        transition(.openDocumentSigning)
      #if FEATURE_DOCUMENT_VERIFICATION
        case .verify:
          presentedRoute = .verifyDocuments
      #endif
      }
    }
  }
#endif

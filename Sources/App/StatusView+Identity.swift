// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import RappRequester
  import SwiftUI

  /// The status row of the ready window: where the app talks to the
  /// holder about signing, and otherwise whose identity is offered.
  extension StatusView {
    /// Whether the currently selected card still requires changing its
    /// initial PIN 2 before document signing is possible (EstEID 2025).
    internal var signingBlockedByInitialPin2: Bool {
      if DocumentSigner.usesRappSigning {
        return availability == .ready && DocumentSigner.remoteRequiresInitialPin2Change
      }
      return availability == .ready
        && retryHealth.pin2RequiresChangeBeforeSigning
    }

    internal var signingUnavailable: Bool {
      if DemoMode.shared.isActive || DocumentSigner.usesRappSigning { return signingRouteBlocked }
      return !selection.permitsSigning
    }

    /// Keep a queued document while a local retry reading is refreshed.
    internal var signingRouteBlocked: Bool {
      #if REFINEID_REMOTE_CARD
        if DocumentSigner.usesRappSigning { return DocumentSigner.selectedPhone == nil }
      #endif
      return signingBlockedByInitialPin2
    }

    internal var safariExtensionStatus: SafariWebEidExtensionStatus {
      SafariWebEidExtensionStatus.shared
    }

    /// Whether the window should show the Safari Web eID extension enablement
    /// guide for the Estonian card currently in the reader.
    internal var showsSafariExtensionNotice: Bool {
      SafariWebEidExtensionStatus.shouldShowGuide(
        isDemoMode: DemoMode.shared.isActive,
        availability: availability,
        isEstonianCard: retryHealth.isEstonianCard,
        extensionState: safariExtensionStatus.state
      )
    }

    internal var safariExtensionObserver: SafariWebEidExtensionStatus.Observer {
      SafariWebEidExtensionStatus.Observer(
        eligible: SafariWebEidExtensionStatus.isEligible(
          isDemoMode: DemoMode.shared.isActive,
          availability: availability,
          isEstonianCard: retryHealth.isEstonianCard
        ),
        status: safariExtensionStatus
      )
    }

    /// Ready when a document is waiting and PIN 2 has been entered for
    /// it: PIN 2 is asked for every signature or batch and kept no longer
    /// (RAPP v26.12.29 §11 item 2).
    internal var canSign: Bool {
      availability == .ready
        && !signingUnavailable
        && signingModel.pending != nil
        && !signingModel.working
    }

    /// Which document controls the window shows now.
    internal var documentControls: StatusDocumentControls {
      StatusDocumentControls(
        availability: availability,
        queued: signingModel.queued,
        signing: signingModel.working,
        failureShown: signingModel.unacknowledgedFailure != nil,
        offersVerification: StatusDocumentControls.defaultOffersVerification,
        signingAvailable: !signingUnavailable
      )
    }

    /// The key panel matches the single-line identity panel's height.
    private var statusKeyWidth: CGFloat {
      statusRowHeight + Self.readySpacing + Self.readySpacing
    }

    /// Whose identity the card or phone offers, or what to attach.
    internal var identityRow: some View {
      HStack(alignment: .center, spacing: Self.readySpacing) {
        identityBox(for: availability)

        statusKey
          .frame(width: statusKeyWidth)
          .frame(maxHeight: .infinity)
          .glassEffect(
            .regular.interactive(), in: .rect(cornerRadius: Self.readySpacing))
      }
      // The card stays the one chosen while it is being used.
      .disabled(signingModel.working)
    }

    @ViewBuilder private var statusKey: some View {
      #if REFINEID_REMOTE_CARD
        RemoteUseButton()
      #else
        PinCodesButton()
      #endif
    }

    internal func identityBox(for state: IdentityAvailability) -> some View {
      statusBox {
        IdentityStateView(
          availability: state, warnsUnavailableCard: activation.warnsUnavailableCard
        )
        .accessibilityIdentifier("loginIdentityStatus")
      }
    }

    private func statusBox<Content: View>(@ViewBuilder content: () -> Content) -> some View {
      content()
        .frame(maxWidth: .infinity, minHeight: statusRowHeight, alignment: .leading)
        .padding(Self.readySpacing)
        .statusPanelSurface()
    }

    /// What signing has to say, or the identity row when it says
    /// nothing and the identity is shown.
    @ViewBuilder
    internal func statusRow(showsIdentity: Bool) -> some View {
      if let message = StatusMessage(signingModel) {
        statusBox {
          StatusMessageRow(
            message: message, requiresAcknowledgement: signingModel.acknowledgement != nil
          ) { signingModel.acknowledgeOutcome() }
        }
      } else if showsIdentity {
        identityRow
      }
    }

    /// A modal prompt can outlive the card it opened for.
    internal func confirmsSelection(_ request: CardRequest) -> Bool {
      guard canSign, request.isCurrent,
        request.local == nil || !model.isReady
      else {
        signingModel.report(
          String(localized: "The card selection changed. Check the card and sign again."))
        return false
      }
      return true
    }

    internal func handleDisappear() {
      activation.stop()
      CardIssueAttention.shared.noteStatusWindowClosed()
    }

    #if FEATURE_DOCUMENT_VERIFICATION
      internal func drainPendingOpenedDocuments() {
        guard showsReadySection, signingModel.canEditQueue, !openedDocuments.urls.isEmpty else {
          return
        }
        _ = accept(openedDocuments.take())
      }
    #endif
  }

#endif

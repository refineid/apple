// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import RappRequester
  import SwiftUI

  /// The status row of the ready window: where the app talks to the
  /// holder about signing, and otherwise whose identity is offered.
  extension StatusView {
    private static let identityBoxPaddingHorizontal: CGFloat = 10
    private static let pinCodesBoxPaddingHorizontal: CGFloat = 12
    private static let identityToKeySpacing: CGFloat = 4
    private static let boxCornerRadius: CGFloat = 10
    private static let boxBorderWidth: CGFloat = 1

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
      #if REFINEID_REMOTE_CARD
        if DocumentSigner.usesRappSigning { return DocumentSigner.selectedPhone == nil }
      #endif
      return signingBlockedByInitialPin2
    }

    internal var safariExtensionStatus: SafariWebEidExtensionStatus {
      SafariWebEidExtensionStatus.shared
    }

    /// Whether the RAPP toolbar toggle belongs in the status window right now.
    internal var showsRemoteUseToolbarButton: Bool {
      #if FEATURE_CONTACTLESS
        !activation.awaitsActivation && !awaitsPassportAccess
      #else
        !activation.awaitsActivation
      #endif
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
    /// (RAPP v26.12.26 §11 item 2).
    internal var canSign: Bool {
      availability == .ready
        && !signingUnavailable
        && selection.permitsSigning
        && signingModel.pending != nil
        && !signingModel.working
        // Not while the card is being read for the stamp: it is one
        // card, and asking it to sign mid-read is asking it to be in
        // two places.
        && !signingModel.readingStamp
    }

    /// Which document controls the window shows now.
    internal var documentControls: StatusDocumentControls {
      StatusDocumentControls(
        availability: availability,
        queued: signingModel.queued,
        signing: signingModel.working,
        readingCard: signingModel.readingStamp,
        failureShown: signingModel.unacknowledgedFailure != nil,
        offersVerification: StatusDocumentControls.defaultOffersVerification,
        signingAvailable: !signingUnavailable
      )
    }

    /// Whose identity the card or phone offers, or what to attach.
    internal var identityRow: some View {
      #if REFINEID_REMOTE_CARD
        IdentityStateView(
          availability: availability,
          warnsUnavailableCard: activation.warnsUnavailableCard
        )
        .frame(minHeight: statusRowHeight)
        // The card stays the one chosen while it is being used.
        .disabled(signingModel.working || signingModel.readingStamp)
        .accessibilityIdentifier("loginIdentityStatus")
      #else
        HStack(spacing: Self.identityToKeySpacing) {
          identityBox(for: availability)

          PinCodesButton()
            .padding(.horizontal, Self.pinCodesBoxPaddingHorizontal)
            .frame(minHeight: statusRowHeight)
            .clipShape(RoundedRectangle(cornerRadius: Self.boxCornerRadius))
            .overlay(
              RoundedRectangle(cornerRadius: Self.boxCornerRadius).strokeBorder(
                Color.secondary, lineWidth: Self.boxBorderWidth))
        }
        // The card stays the one chosen while it is being used.
        .disabled(signingModel.working || signingModel.readingStamp)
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
        .padding(.horizontal, Self.identityBoxPaddingHorizontal)
        .frame(maxWidth: .infinity, minHeight: statusRowHeight, alignment: .leading)
        .overlay {
          RoundedRectangle(cornerRadius: Self.boxCornerRadius)
            .strokeBorder(.secondary, lineWidth: Self.boxBorderWidth)
            .allowsHitTesting(false)
        }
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
  }

#endif

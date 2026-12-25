// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import SwiftUI

  extension StatusView {
    private static let formInset: CGFloat = 20
    internal static let readySpacing: CGFloat = 10

    private static let actionGapCount: CGFloat = 2
    private static let actionGapAdjustment = (padding + formInset) / actionGapCount - readySpacing

    internal static var centeredActionTopPadding: CGFloat {
      readySpacing + actionGapAdjustment
    }

    @ViewBuilder internal var statusForm: some View {
      if showsReadySection || showsStandaloneReading {
        VStack(spacing: Self.readySpacing) {
          if showsStandaloneReading {
            identityBox(for: .cardWithoutIdentity)
          } else {
            statusRow(showsIdentity: documentControls.showsIdentity)
            #if FEATURE_CONTACTLESS
              if documentControls.showsIdentity, StatusMessage(signingModel) == nil {
                inlineContactlessPanel
              }
            #endif
            if documentControls.showsIdentity,
              showsSafariExtensionNotice,
              StatusMessage(signingModel) == nil
            {
              safariExtensionNotice
            }
            if documentControls.showsIdentity,
              signingBlockedByInitialPin2,
              StatusMessage(signingModel) == nil
            {
              pin2ChangeNotice
            }
          }
          if showsStandaloneReading ? !signingModel.queued.isEmpty : documentControls.showsDocuments
          {
            documentSection
          }
          if showsReadySection {
            readySection
          }
        }
        .padding([.horizontal, .top], Self.formInset)
        .padding(
          .bottom,
          showsReadySection && !documentControls.actions.isEmpty
            ? Self.formInset - Self.actionGapAdjustment : Self.formInset)
      } else {
        groupedForm
      }
    }

    #if FEATURE_CONTACTLESS
      internal var showsContactlessEntry: Bool {
        awaitsPassportAccess || awaitsStandaloneAccessNumber || asksStandaloneForCardSlot
      }
    #endif

    @ViewBuilder internal var formBody: some View {
      #if FEATURE_CONTACTLESS
        if awaitsPassportAccess {
          Section {
            PassportCardSection().id(DocumentRegistry.shared.singlePassport?.documentID)
          }
        } else if awaitsStandaloneAccessNumber {
          Section {
            sealedCardView
          }
        } else if asksStandaloneForCardSlot {
          cardSlotSection
        } else {
          sharedFormBody
        }
      #else
        sharedFormBody
      #endif
    }

    internal var showsReadySection: Bool {
      #if FEATURE_CONTACTLESS
        !showsContactlessEntry
          && !activation.awaitsActivation && !activation.isReading && !shouldShowPairingPrompt
      #else
        !activation.awaitsActivation && !activation.isReading && !shouldShowPairingPrompt
      #endif
    }

    internal var showsStandaloneReading: Bool {
      #if FEATURE_CONTACTLESS
        if showsContactlessEntry { return false }
      #endif
      return activation.isReading && !activation.awaitsActivation
    }

    internal var panelOutline: some View {
      RoundedRectangle(cornerRadius: Self.readySpacing).strokeBorder(.secondary)
        .allowsHitTesting(false)
    }

    #if FEATURE_CONTACTLESS
      /// Inline CAN or slot prompt shown beneath the ready card stack when an
      /// additional card or passport rests on the contactless reader.
      @ViewBuilder internal var inlineContactlessPanel: some View {
        if showsInlinePassportAccess {
          VStack(alignment: .leading, spacing: Self.readySpacing) {
            PassportCardSection().id(DocumentRegistry.shared.singlePassport?.documentID)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(Self.readySpacing)
          .overlay { panelOutline }
        } else if showsInlineContactlessAccess {
          VStack(alignment: .leading, spacing: Self.readySpacing) {
            sealedCardView
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(Self.readySpacing)
          .overlay { panelOutline }
        } else if showsInlineCardSlotNotice {
          Text("Put the card in the reader's card slot.")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Self.readySpacing)
            .overlay { panelOutline }
        }
      }
    #endif

    internal var safariExtensionNotice: some View {
      VStack(spacing: Self.readySpacing) {
        Text(
          "Enable the RefineID Web eID extension in Safari to log in with an Estonian ID card."
        )
        .foregroundStyle(.orange)
        .multilineTextAlignment(.center)
        Button("Open Safari Settings…") {
          safariExtensionStatus.openPreferences()
        }
        .accessibilityIdentifier("openSafariExtensionSettings")
      }
      .frame(maxWidth: .infinity)
      .padding(Self.readySpacing)
      .overlay { panelOutline }
      .accessibilityIdentifier("safariExtensionDisabledNotice")
    }

    internal var pin2ChangeNotice: some View {
      Text("Change PIN 2 so you can sign documents.")
        .foregroundStyle(.orange)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: StatusDocumentSection.dropHeight)
        .padding(Self.readySpacing)
        .overlay { panelOutline }
        .accessibilityIdentifier("pin2ChangeRequiredNotice")
    }

    private var groupedForm: some View {
      Form {
        formBody
      }
      .formStyle(.grouped)
      .scrollBounceBehavior(.basedOnSize)
      .fixedSize(horizontal: false, vertical: true)
    }

    /// The form without the contactless entry: activation, reading,
    /// pairing prompt, or the ready section.
    @ViewBuilder internal var sharedFormBody: some View {
      if activation.awaitsActivation {
        activationSection
      } else if activation.isReading {
        readingSection
      } else if shouldShowPairingPrompt {
        pairingPromptSection
      }
    }
  }

#endif

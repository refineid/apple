// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_REMOTE_CARD
  import CardCore
  import SwiftUI

  internal struct IOSRemoteWebEidForm: View {
    internal let session: IOSWebEidCoordinator.ActiveSession
    internal let confirm: () -> Void

    internal var body: some View {
      Form {
        LabeledContent(
          String(localized: "Website"),
          value: WebEidLabels.originText(for: session.request.command))
        Section {
          Button {
            confirm()
          } label: {
            if session.isBusy {
              ProgressView()
            } else {
              Text(WebEidLabels.confirmTitle(for: session.request.command))
            }
          }
          .disabled(session.isBusy)
          .accessibilityIdentifier("webEidConfirm")
        } footer: {
          Text("Enter Basic PIN 1 on your paired phone.")
        }
      }
    }
  }
#endif

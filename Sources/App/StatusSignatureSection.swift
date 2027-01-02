// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import SwiftUI
  /// The signing configuration for ready documents.
  ///
  /// The format choice; its action is in the button bar.
  internal struct StatusSignatureSection: View {
    internal let signing: SignDocumentModel
    @Binding internal var format: SignatureFormat
    /// Where the card operations go; nowhere while several cards wait
    /// for the holder's choice.
    internal let target: ReaderTarget

    private var everyOneAPdf: Bool {
      !signing.queued.isEmpty && signing.queued.allSatisfy(SignatureFormat.isPdf)
    }

    internal var body: some View {
      if signing.pending != nil {
        Section {
          if everyOneAPdf {
            SignatureFormatRow(documents: signing.queued, format: $format)
          }
        }
        .task {
          guard !DemoMode.shared.isActive else { return }
          await TrustedListStore.shared.refreshIfNeeded()
        }
        .onChange(of: DocumentRegistry.shared.binding(for: target)) { previous, current in
          if previous != nil, previous != current, !signing.working {
            signing.cardRemoved()
          }
        }
        .onChange(of: target) { used, _ in
          // Any failure shown belongs to the card used before.
          if case .slot = used, !signing.working {
            signing.cardRemoved()
          }
        }
      }
    }
  }

#endif

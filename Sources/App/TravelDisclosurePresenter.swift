// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD && REFINEID_LOCAL_CARD
  import CardCore
  import RappEngine
  import SwiftUI
  #if os(iOS)
    import UIKit
  #endif

  internal struct TravelDisclosurePresenter: ViewModifier {
    @ObservedObject private var disclosure = TravelDisclosure.shared
    @Environment(\.scenePhase)
    private var phase

    internal func body(content: Content) -> some View {
      content
        .sheet(
          item: Binding(
            get: { disclosure.prompt },
            set: { [presented = disclosure.prompt?.identifier] next in
              if next == nil, let presented {
                disclosure.resolve(presented, allow: false, entered: nil)
              }
            })
        ) { prompt in
          TravelDisclosureView(prompt: prompt)
            .id(prompt.identifier)
            .onDisappear { disclosure.resolve(prompt.identifier, allow: false, entered: nil) }
        }
        .onChange(of: phase) { _, state in
          #if os(iOS)
            if state != .active { disclosure.interruptReader() }
          #endif
          if state == .background { disclosure.endPresentation() }
          if state != .active, let prompt = disclosure.prompt {
            disclosure.resolve(prompt.identifier, allow: false, entered: nil)
          }
        }
        #if os(iOS)
          .safeAreaInset(edge: .bottom, spacing: 0) {
            if let progress = disclosure.readerProgress {
              HStack {
                TravelDocumentMeter(percentage: progress.percentage)
                Button("Cancel", role: .cancel) {
                  disclosure.cancel(session: progress.session, operation: progress.operation)
                }
              }
              .padding()
              .frame(maxWidth: .infinity)
              .background(.bar)
            }
          }
          .onReceive(
            NotificationCenter.default.publisher(
              for: UIApplication.protectedDataWillBecomeUnavailableNotification)
          ) { _ in
            disclosure.endPresentation()
          }
        #endif
    }
  }

#endif

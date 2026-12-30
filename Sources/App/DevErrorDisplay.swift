// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import SwiftUI

  /// Keep collecting errors while the report is closed.
  internal struct DevErrorDisplay: ViewModifier {
    #if os(iOS)
      /// Present tools over the current document so dismissing them keeps its place.
      internal struct Tools: View {
        private static let diagnosticsTitle: String = {
          let title = String(localized: "Diagnostics")
          guard let version = BundledVersions.read(from: .main).applicationWithSource else {
            return title
          }
          return title + " - " + version
        }()

        @State private var showsDiagnostics = false
        @State private var showsTiming = false

        internal var body: some View {
          Menu {
            Button(Self.diagnosticsTitle, systemImage: "stethoscope") {
              showsDiagnostics = true
            }
            .accessibilityIdentifier("diagnosticsButton")
            Button("Card Timing", systemImage: "stopwatch") {
              showsTiming = true
            }
            .accessibilityIdentifier("cardTimingButton")
            Button(
              "Errors (\(DevErrorModel.shared.entries.count))",
              systemImage: "exclamationmark.triangle"
            ) {
              DevErrorModel.shared.isListShown = true
            }
            .accessibilityIdentifier("developmentErrors")
          } label: {
            Label("Diagnostics", systemImage: "ladybug")
          }
          .accessibilityIdentifier("developmentMenu")
          .sheet(isPresented: $showsDiagnostics) {
            page($showsDiagnostics) {
              DiagnosticsView().accessibilityIdentifier("diagnosticReport")
            }
          }
          .sheet(isPresented: $showsTiming) {
            page($showsTiming) { CardTimingView().accessibilityIdentifier("cardTimingReport") }
          }
        }

        private func page(_ presented: Binding<Bool>, @ViewBuilder content: () -> some View)
          -> some View
        {
          NavigationStack {
            content()
              .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                  Button(role: .close) { presented.wrappedValue = false }
                    .accessibilityIdentifier("closeDevelopmentReport")
                }
              }
          }
        }
      }
    #endif

    @Bindable private var model = DevErrorModel.shared
    @Environment(\.scenePhase)
    private var scenePhase

    internal func body(content: Content) -> some View {
      content
        #if os(iOS)
          .sheet(isPresented: $model.isListShown) {
            DevErrorList(model: model)
            .presentationDetents([.medium, .large])
          }
          .task { model.start() }
        #else
          .task { DevErrorWindow.shared.start() }
        #endif
        .onChange(of: scenePhase) { _, phase in
          if phase == .active { model.reload() }
        }
    }
  }
#endif

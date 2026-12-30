// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
  import SwiftUI

  /// The Mac status window footer.
  internal struct CardSetupFooter: View {
    private static let basePadding: CGFloat = 12
    private static let padding = basePadding
    private static let verticalPadding = basePadding
    private static let demoBackgroundRedComponent: Double = 0.68
    private static let demoBackgroundGreenComponent: Double = 0.04
    private static let demoBackgroundBlueComponent: Double = 0.04

    #if DEBUG
      /// Read from the bundle at run time: the stamp scripts renumber
      /// every install, and a hardcoded copy would trail them.
      private static let diagnosticsTitle: String = {
        let title = String(localized: "Diagnostics")
        guard let version = BundledVersions.read(from: .main).applicationWithSource else {
          return title
        }
        return title + " - " + version
      }()
    #endif

    /// Whether this run is demonstrating the flow without a card.
    internal let isDemonstration: Bool

    internal var body: some View {
      if isDemonstration {
        demonstration
      } else {
        development
      }
    }

    @ViewBuilder private var demonstration: some View {
      if !ProcessInfo.processInfo.arguments.contains("--hide-diagnostics") {
        Text("DEMO MODE")
          .font(.headline)
          .foregroundStyle(.white)
          .accessibilityIdentifier("demoModeNotice")
          .padding(.vertical, Self.verticalPadding)
          .frame(maxWidth: .infinity)
          .background(
            Color(
              red: Self.demoBackgroundRedComponent,
              green: Self.demoBackgroundGreenComponent,
              blue: Self.demoBackgroundBlueComponent
            ))
      }
    }

    /// The route into diagnostics, in development builds only, named
    /// with the exact build it belongs to.
    @ViewBuilder private var development: some View {
      VStack(spacing: 0) {
        #if DEBUG
          if !ProcessInfo.processInfo.arguments.contains("--hide-diagnostics") {
            NavigationLink {
              DiagnosticsView()
            } label: {
              Label(Self.diagnosticsTitle, systemImage: "stethoscope")
            }
            .accessibilityIdentifier("diagnosticsButton")
            .padding(.vertical, Self.padding)
            .frame(maxWidth: .infinity)
            .background(.bar)
          }
        #endif
      }
    }
  }
#endif

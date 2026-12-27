// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import SwiftUI

  /// Terminal completion or blocking-notice view shown inside ``IOSWebEidSheetView``.
  internal struct IOSWebEidStatusView: View {
    // MARK: Nested Types

    private enum Layout {
      static let updateHintSeconds = 5
      static let iconSize: CGFloat = 48
      static let spacing: CGFloat = 14
      static let padding: CGFloat = 24
    }

    // MARK: Properties

    internal let symbol: String
    internal let tint: Color
    internal let heading: String
    internal let origin: String
    internal let detail: String
    internal let buttonTitle: String
    internal let onDone: () -> Void

    // MARK: Computed Properties

    internal var body: some View {
      VStack(spacing: Layout.spacing) {
        Spacer()
        Image(systemName: symbol)
          .font(.system(size: Layout.iconSize))
          .foregroundStyle(tint)
          .accessibilityHidden(true)
        Text(heading)
          .font(.title3.weight(.semibold))
          .multilineTextAlignment(.center)
        Text(origin)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
        Text(detail)
          .font(.body)
          .multilineTextAlignment(.center)
        Button(buttonTitle, action: onDone)
          .buttonStyle(.borderedProminent)
          .accessibilityIdentifier("webEidDone")
        Spacer()
      }
      .padding(Layout.padding)
    }

    internal static func completed(title: String, origin: String, onDone: @escaping () -> Void)
      -> Self
    {
      Self(
        symbol: "checkmark.circle.fill",
        tint: .green,
        heading: title,
        origin: origin,
        detail: String(localized: "Return to Safari to continue."),
        buttonTitle: String(localized: "Done"),
        onDone: onDone)
    }

    internal static func updateHint(nonce: UUID, coordinator: IOSWebEidCoordinator) -> some View {
      Text("Check for RefineID updates on both devices.")
        .multilineTextAlignment(.center)
        .padding()
        .task(id: nonce) {
          try? await Task.sleep(for: .seconds(Layout.updateHintSeconds))
          guard !Task.isCancelled, coordinator.phase == .checkForUpdates(nonce) else { return }
          coordinator.handleSheetDismissed(for: nil)
        }
    }
  }
#endif

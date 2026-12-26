// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_REMOTE_CARD

  import RappRequester
  import SwiftUI

  /// The button at the right end of the window's toolbar, in the title bar.
  ///
  /// A local card suspends remote use and hides the switch until removal.
  internal struct RemoteUseButton: View {
    private let remoteUse = RemoteUseSwitch.shared
    private let registry = PersistentTokenRegistry.shared

    @ObservedObject private var cardPresence = CardPresence.shared
    @ObservedObject private var demoMode = DemoMode.shared

    /// Whether a card is in this Mac's reader, or in a demonstration's
    /// virtual one.
    private var readerCardIsPresent: Bool {
      #if DEBUG
        if DemoPairedPhone.isShown { return false }
      #endif
      return demoMode.isActive ? demoMode.isReaderCardPresent : cardPresence.isReaderCardPresent
    }

    private var state: RemoteUseState {
      #if DEBUG
        if DemoPairedPhone.isShown { return .connected }
      #endif
      return RemoteUseState.derive(
        isOn: remoteUse.isOn,
        sessionOpen: registry.holderSessionOpen,
        blockage: remoteUse.blockage)
    }

    internal var body: some View {
      if !readerCardIsPresent {
        Button {
          remoteUse.toggle()
        } label: {
          Image(systemName: state.symbolName)
            .foregroundStyle(Self.style(state.tone))
            .replacingSymbol()
        }
        .help(Text(state.help))
        .accessibilityLabel(Text(RemoteUseState.label))
        .accessibilityValue(Text(state.value))
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("remoteUseSwitch")
      }
    }

    private static func style(_ tone: RemoteUseState.Tone) -> AnyShapeStyle {
      switch tone {
      case .neutral:
        AnyShapeStyle(.secondary)

      case .connected:
        AnyShapeStyle(.green)

      case .warning:
        AnyShapeStyle(.orange)
      }
    }
  }

#endif

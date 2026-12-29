// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import SwiftUI

  /// macOS menu-bar commands for RefineID.
  internal struct RefineIDCommands: Commands {
    @ObservedObject internal var demoMode: DemoMode
    internal let demoModeBinding: Binding<Bool>
    internal let openTravelDocument: () -> Void

    internal var body: some Commands {
      CommandGroup(replacing: .appInfo) {
        Button("About RefineID") {
          ProductSite.presentAboutPanel()
        }
      }
      CommandGroup(after: .toolbar) {
        Button(String(localized: "Travel Document…")) {
          openTravelDocument()
        }
        .keyboardShortcut("t", modifiers: [.command, .shift])
        .disabled(!TravelDocumentWindow.Selection.canOpen)
        Divider()
        Toggle(String(localized: "Demo Mode"), isOn: demoModeBinding)
          .keyboardShortcut("d", modifiers: [.command, .option])
        if demoMode.isActive {
          Button(String(localized: "Edit Virtual Card…")) {
            demoMode.setEditorPresented(true)
          }
          .keyboardShortcut("e", modifiers: [.command, .option])
        }
      }
      CommandGroup(replacing: .help) {
        // Intentionally empty: no help item, so no Help menu.
      }
      #if DEBUG
        CommandGroup(before: .windowList) {
          if DevErrorModel.isEnabled {
            Button {
              DevErrorWindow.shared.show()
            } label: {
              Text(verbatim: "Errors")
            }
          }
        }
      #endif
    }
  }

#endif

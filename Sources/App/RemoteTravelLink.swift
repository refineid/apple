// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import SwiftUI

  /// Keep the selected scanner fixed while the sheet is presented.
  internal struct RemoteTravelLink<Content: View>: View {
    private let width: CGFloat = 520
    private let scanner: RemoteTravelScanner
    private let label: Content

    @Environment(\.scenePhase)
    private var phase
    @State private var selected: RemoteTravelScanner?

    internal var body: some View {
      Button {
        guard phase == .active, scanner.isCurrent else { return }
        selected = scanner
      } label: {
        label
      }
      .buttonStyle(.plain)
      .sheet(
        isPresented: Binding(
          get: { selected != nil }, set: { if !$0 { selected = nil } })
      ) {
        if let selected {
          #if os(macOS)
            VStack {
              RemoteTravelView(scanner: selected)
              done
            }
            .padding()
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width)
          #else
            NavigationStack {
              RemoteTravelView(scanner: selected)
                .navigationTitle("Travel Document")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { done } }
            }
          #endif
        }
      }
      .onChange(of: scanner) { _, _ in selected = nil }
      .onChange(of: phase) { _, current in
        if current != .active { selected = nil }
      }
    }

    private var done: some View {
      Button("Done") { selected = nil }
    }

    internal init(scanner: RemoteTravelScanner, @ViewBuilder label: () -> Content) {
      self.scanner = scanner
      self.label = label()
    }
  }
#endif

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
    @State private var selected: RemoteTravelPresentation?

    internal var body: some View {
      Button {
        guard selected == nil, phase == .active, scanner.isCurrent else { return }
        selected = RemoteTravelPresentation(scanner: scanner)
      } label: {
        label
      }
      .buttonStyle(.plain)
      .travelPresentation(item: $selected) { opening in
        #if os(macOS)
          VStack {
            RemoteTravelView(opening: opening) { close(opening) }
            done(opening)
          }
          .padding()
          .fixedSize(horizontal: false, vertical: true)
          .frame(width: width)
        #else
          NavigationStack {
            RemoteTravelView(opening: opening) { close(opening) }
              .navigationTitle("Travel Document")
              .navigationBarTitleDisplayMode(.inline)
              .toolbar { ToolbarItem(placement: .confirmationAction) { done(opening) } }
          }
        #endif
      }
      .onChange(of: scanner) { _, next in
        if let selected, selected.scanner != next { close(selected) }
      }
      .onChange(of: phase) { _, current in
        if current != .active, let selected { close(selected) }
      }
    }

    internal init(scanner: RemoteTravelScanner, @ViewBuilder label: () -> Content) {
      self.scanner = scanner
      self.label = label()
    }

    private func done(_ opening: RemoteTravelPresentation) -> some View {
      Button("Done") { close(opening) }
    }

    private func close(_ opening: RemoteTravelPresentation) {
      guard selected === opening else { return }
      opening.reads.clear()
      selected = nil
    }
  }
#endif

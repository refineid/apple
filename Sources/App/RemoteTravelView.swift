// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import RappEngine
  import SwiftUI

  /// The sealed result is the only source of fields.
  internal struct RemoteTravelView: View {
    nonisolated private static let percentScale = 100
    internal let opening: RemoteTravelPresentation
    internal let dismiss: () -> Void

    @ObservedObject private var demoMode = DemoMode.shared
    @ObservedObject private var presence = CardPresence.shared
    @Environment(\.scenePhase)
    private var phase

    private var scanner: RemoteTravelScanner { opening.scanner }
    private var reads: RemoteTravelReads { opening.reads }
    private var current: Bool {
      !demoMode.isActive && !presence.blocksPhone && scanner.isCurrent
    }
    private var active: Bool { phase == .active && current }

    internal var body: some View {
      let attempt = active ? reads.attempt : nil
      presentation
        .formStyle(.grouped)
        .privacySensitive()
        .task(id: attempt) {
          guard let attempt else { return }
          await read(attempt)
        }
        .onChange(of: current, initial: true) { _, valid in
          if !valid { close() }
        }
        .onChange(of: phase, initial: true) { previous, next in
          if next == .background || (previous == .active && next != .active) { close() }
        }
        .onDisappear { reads.clear() }
    }

    @ViewBuilder private var presentation: some View {
      #if os(iOS)
        VStack(spacing: 0) {
          if active, let result = reads.result {
            TravelDocumentPage(
              details: TravelDocumentPresentation(values: result.details), media: result.media,
              includeName: scanner.name == nil
            ) { waiting }
          } else if active {
            VStack { waiting }
              .padding()
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
      #else
        Form {
          if active {
            if let result = reads.result {
              TravelDocumentImages(
                media: result.media, mrz: nil, loading: reads.attempt != nil, load: request)
              status
              TravelDocumentDetails(values: result.details)
            } else {
              waiting
            }
          }
        }
      #endif
    }

    @ViewBuilder private var status: some View {
      if reads.attempt != nil {
        TravelDocumentMeter(percentage: reads.percentage)
        Button("Cancel", role: .cancel, action: cancel)
      }
      if reads.failed {
        Text("Could not read travel document data.")
          .foregroundStyle(.secondary)
      }
    }

    @ViewBuilder private var waiting: some View {
      if let name = scanner.name {
        #if os(iOS)
          TravelIdentityRow(name: name, identifier: "remoteTravelName")
        #else
          Text(verbatim: name)
            .font(.headline)
            .accessibilityIdentifier("remoteTravelName")
        #endif
      }
      status
    }

    #if os(macOS)
      private func request(_ item: TravelDocumentMedia.Item) {
        if active { reads.request(item) }
      }
    #endif

    private func read(_ operation: UUID) async {
      guard !Task.isCancelled, active, reads.claim(operation) else { return }
      do {
        let response = try await scanner.read(fields: reads.fields) { count in
          let percent = count.accepted * Self.percentScale / count.total
          Task { @MainActor in reads.report(percent, for: operation) }
        }
        guard !Task.isCancelled, active else { return }
        reads.finish(operation, response: response)
      } catch RappHeldRequesterSession.OperationError.terminal(.userCancelled) {
        guard !Task.isCancelled, active, reads.attempt == operation else { return }
        cancel()
      } catch {
        guard !Task.isCancelled, active else { return }
        reads.finish(operation, response: nil)
      }
    }

    private func cancel() {
      if reads.result == nil {
        close()
      } else {
        reads.cancel()
      }
    }

    private func close() {
      reads.clear()
      dismiss()
    }
  }
#endif

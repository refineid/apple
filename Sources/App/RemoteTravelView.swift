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
      Form {
        if active {
          if reads.result == nil, let name = scanner.name {
            Text(verbatim: name)
              .font(.headline)
              .accessibilityIdentifier("remoteTravelName")
          }
          if let result = reads.result {
            images(result, loading: attempt != nil)
          }
          if attempt != nil {
            TravelDocumentMeter(percentage: reads.percentage)
            Button("Cancel", role: .cancel, action: cancel)
          }
          if reads.failed {
            Text("Could not read travel document data.")
              .foregroundStyle(.secondary)
          }
          if let result = reads.result {
            TravelDocumentDetails(values: result.details)
          }
        }
      }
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

    private func images(_ result: RemoteTravelResult, loading: Bool) -> some View {
      #if os(iOS)
        TravelDocumentImages(
          media: result.media, details: TravelDocumentPresentation(values: result.details),
          loading: loading
        ) { item in
          if active { reads.request(item) }
        }
      #else
        TravelDocumentImages(media: result.media, mrz: nil, loading: loading) { item in
          if active { reads.request(item) }
        }
      #endif
    }

    private func read(_ operation: UUID) async {
      guard !Task.isCancelled, active, reads.claim(operation) else { return }
      do {
        let response = try await scanner.read(item: reads.item) { count in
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

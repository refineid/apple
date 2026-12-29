// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import RappEngine
  import SwiftUI

  /// One request at a time.
  ///
  /// The sealed result is the only source of fields.
  internal struct RemoteTravelView: View {
    nonisolated private static let percentScale = 100
    internal let scanner: RemoteTravelScanner

    @Environment(\.scenePhase)
    private var phase
    @State private var attempt: UUID?
    @State private var item: TravelDocumentMedia.Item?
    @State private var percentage: Int?
    @State private var result: RemoteTravelResult?
    @State private var failed = false

    internal var body: some View {
      Form {
        if phase == .active, scanner.isCurrent {
          if result == nil, let name = scanner.name {
            Text(verbatim: name)
              .font(.headline)
              .accessibilityIdentifier("remoteTravelName")
          }
          if let result {
            TravelDocumentImages(media: result.media, mrz: nil, loading: attempt != nil) { item in
              start(item)
            }
          }
          if attempt != nil {
            TravelDocumentMeter(percentage: percentage)
            Button("Cancel", role: .cancel, action: cancel)
          } else if result == nil {
            Button("Scan") { start(nil) }
              .accessibilityIdentifier("requestRemoteTravel")
          }
          if failed {
            Text("Could not read travel document data.")
              .foregroundStyle(.secondary)
          }
          if let result {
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
      .onChange(of: scanner.isCurrent) { _, current in
        if !current { clear() }
      }
      .onChange(of: phase) { _, current in
        if current != .active { clear() }
      }
      .onDisappear { clear() }
    }

    private func start(_ item: TravelDocumentMedia.Item?) {
      guard attempt == nil, scanner.isCurrent, phase == .active else { return }
      self.item = item
      failed = false
      attempt = UUID()
    }

    private func read(_ operation: UUID) async {
      guard scanner.isCurrent, phase == .active else { return }
      do {
        let requested = item
        let response = try await scanner.read(item: requested) { count in
          let percent = count.accepted * Self.percentScale / count.total
          Task { @MainActor in
            guard attempt == operation, percent > (percentage ?? -1) else { return }
            percentage = percent
          }
        }
        guard !Task.isCancelled, scanner.isCurrent, phase == .active, attempt == operation
        else { return }
        if let requested {
          if let merged = result?.adding(response, for: requested) {
            result = merged
          } else {
            failed = true
          }
        } else {
          result = response
        }
      } catch {
        guard !Task.isCancelled, attempt == operation else { return }
        failed = true
      }
      cancel()
    }

    private func cancel() {
      attempt = nil
      percentage = nil
      item = nil
    }

    private func clear() {
      cancel()
      result = nil
      failed = false
    }
  }
#endif

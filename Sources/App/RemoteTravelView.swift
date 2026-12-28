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
    @State private var percentage: Int?
    @State private var result: RemoteTravelResult?
    @State private var failed = false

    internal var body: some View {
      Form {
        if phase == .active, scanner.isCurrent {
          if let name = scanner.name ?? result?.name {
            Text(verbatim: name)
              .font(.headline)
              .accessibilityIdentifier("remoteTravelName")
          }
          if let result {
            TravelDocumentImages(portrait: result.portrait, signature: result.signature, mrz: nil)
            if let number = result.number {
              LabeledContent("Document Number", value: number)
            }
          } else if attempt != nil {
            TravelDocumentMeter(percentage: percentage)
            Button("Cancel", role: .cancel, action: clear)
          } else {
            Button("Scan", systemImage: "person.text.rectangle") {
              failed = false
              attempt = UUID()
            }
            .accessibilityIdentifier("requestRemoteTravel")
            if failed {
              Text("Could not read travel document data.")
                .foregroundStyle(.secondary)
            }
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

    private func read(_ operation: UUID) async {
      guard scanner.isCurrent, phase == .active else { return }
      do {
        let response = try await scanner.read { count in
          let percent = count.accepted * Self.percentScale / count.total
          Task { @MainActor in
            guard attempt == operation, percent > (percentage ?? -1) else { return }
            percentage = percent
          }
        }
        guard !Task.isCancelled, scanner.isCurrent, phase == .active, attempt == operation
        else { return }
        result = response
      } catch {
        guard !Task.isCancelled, attempt == operation else { return }
        failed = true
      }
      attempt = nil
      percentage = nil
    }

    private func clear() {
      attempt = nil
      percentage = nil
      result = nil
      failed = false
    }
  }
#endif

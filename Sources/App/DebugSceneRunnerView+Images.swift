// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation

  extension DebugSceneRunnerView {
    private static let scanSeconds = 3

    /// Read the selected personal card through the same route as the home page.
    @MainActor
    internal static func checkImages() async -> Bool {
      await withCheckedContinuation { resumed in
        CardPresence.shared.afterInitialScan(atMost: .seconds(scanSeconds)) { resumed.resume() }
      }
      let registry = DocumentRegistry.shared
      guard let selection = registry.antennaRegistration(on: registry.sessionRoute),
        let number = TravelIdentity.accessNumber(for: selection)
      else {
        DebugConsole.emit("preview unavailable: no selected antenna")
        return false
      }
      if ProcessInfo.processInfo.arguments.contains("--preview-only") {
        let cached = AntennaTravelCache.shared.summary(for: selection)
        guard cached?.media.loaded[.portrait] != nil else { return false }
        DebugConsole.emit("preview restored")
        return true
      }
      do {
        let result = try await TravelDocumentReader.read(
          accessNumber: number,
          target: .init(source: .nearField, pairedRoute: nil, borrowedFrom: nil),
          payload: .details,
          expectedCertificate: selection.registration.certificate,
          progress: { _ in
            // The system sheet shows byte progress.
          })
        guard selection.isCurrent, result.document.hasVerifiedImages else { return false }
        guard AntennaTravelCache.shared.remember(result.document, for: selection) else {
          return false
        }
        DebugConsole.emit("verified preview: true")
        return true
      } catch {
        DebugConsole.emit("verified preview: false")
        return false
      }
    }
  }
#endif

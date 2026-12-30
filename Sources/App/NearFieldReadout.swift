// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import Foundation

  /// Draw from a single queue, including while a slow card command blocks the worker.
  ///
  /// A stopped readout cannot overwrite the next session's sheet.
  internal final class NearFieldReadout: @unchecked Sendable {
    private static let refreshMilliseconds = 250
    private static let refresh: DispatchTimeInterval = .milliseconds(refreshMilliseconds)
    private let queue = DispatchQueue(label: "fi.refineid.nfc.readout")
    private var timer: DispatchSourceTimer?
    private var message = ""
    private var stopped = false

    internal static func format(_ message: String, statistics: String) -> String {
      guard message.contains("%") else { return message }
      let compact = message.replacingOccurrences(of: "\n\n", with: "\n")
      return compact + "\n" + statistics
    }

    internal func update(
      _ text: String,
      measurement: ExtensionTrace.NFCMeasurement,
      draw: @escaping @Sendable (String) -> Void
    ) {
      queue.async { [self] in
        guard !stopped else { return }
        message = text
        if timer == nil {
          let ticker = DispatchSource.makeTimerSource(queue: queue)
          ticker.schedule(deadline: .now() + Self.refresh, repeating: Self.refresh)
          ticker.setEventHandler { [weak self] in
            guard let self, !stopped, message.contains("%") else { return }
            draw(render(measurement))
          }
          timer = ticker
          ticker.resume()
        }
        draw(render(measurement))
      }
    }

    private func render(_ measurement: ExtensionTrace.NFCMeasurement) -> String {
      Self.format(message, statistics: measurement.snapshot.display(elapsed: measurement.elapsed))
    }

    internal func stop() {
      queue.sync {
        stopped = true
        timer?.cancel()
        timer = nil
      }
    }
  }
#endif

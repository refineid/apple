// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// Runs the timing probe and shows every run, newest first.
  internal struct CardTimingView: View {
    @StateObject private var probe = CardTimingProbe()

    internal var body: some View {
      List {
        controls
        ForEach(probe.runs.reversed(), id: \.identifier) { run in
          section(for: run)
        }
      }
      .navigationTitle("Card Timing")
    }

    // MARK: Computed Properties

    /// Every run as text, newest last, ready to paste into a report.
    private var report: String {
      var lines = ["NFC card timing, \(CardTimingProbe.device)"]
      for run in probe.runs {
        lines.append("")
        lines.append(
          "run \(run.started.formatted(date: .omitted, time: .standard)) [\(run.conditions)]: "
            + "card after \(Self.text(run.cardArrivalMilliseconds)) ms, "
            + "field \(Self.text(run.fieldMilliseconds)) ms, \(run.outcome)")
        for exchange in run.exchanges {
          lines.append(
            "  \(exchange.name): \(Self.text(exchange.milliseconds)) ms, "
              + "\(exchange.received) B, SW \(exchange.statusWord)")
        }
      }
      return lines.joined(separator: "\n")
    }

    private var controls: some View {
      Section {
        Button {
          Task { await probe.run() }
        } label: {
          Label("Time the Card", systemImage: "stopwatch")
        }
        .disabled(probe.isRunning)
        Button {
          UIPasteboard.general.string = report
        } label: {
          Label("Copy Report", systemImage: "doc.on.doc")
        }
        .disabled(probe.runs.isEmpty)
        Button(role: .destructive) {
          probe.clear()
        } label: {
          Label("Clear", systemImage: "trash")
        }
        .disabled(probe.runs.isEmpty)
      } header: {
        Text(CardTimingProbe.device)
      }
    }

    private static func text(_ milliseconds: Double) -> String {
      String(format: "%.1f", milliseconds)
    }

    private func section(for run: CardTimingProbe.Run) -> some View {
      Section {
        ForEach(run.exchanges, id: \.identifier) { exchange in
          LabeledContent(exchange.name) {
            let time = exchange.milliseconds.formatted(.number.precision(.fractionLength(1)))
            Text("\(exchange.received) B  \(time) ms").monospacedDigit()
          }
        }
        LabeledContent("Field") {
          Text("\(run.fieldMilliseconds, format: .number.precision(.fractionLength(1))) ms")
            .monospacedDigit()
        }
        Text(run.outcome)
          .font(.footnote)
        Text(run.conditions)
          .font(.footnote)
      } header: {
        Text(run.started, format: .dateTime.hour().minute().second())
      }
    }
  }
#endif

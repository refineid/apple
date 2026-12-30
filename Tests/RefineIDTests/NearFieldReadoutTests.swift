// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import Foundation
  import os
  import Testing

  @testable import RefineIDTestHost

  @Suite
  internal struct NearFieldReadoutTests {
    @Test
    internal func developmentReadoutCountsRepliesAndStopsWithTheField() {
      let measurement = ExtensionTrace.NFCMeasurement()
      measurement.received(2, after: .milliseconds(50))
      measurement.received(8, after: .milliseconds(200))
      let totals = measurement.snapshot
      #expect(totals.waiting == .milliseconds(250))
      #expect(totals.longest == .milliseconds(200))
      #expect(totals.replies == 2)
      #expect(totals.bytes == 10)
      let statistics = totals.display(elapsed: .seconds(1))
      #expect(statistics == "10 B  1.0 s")
      let title = "Reading\n\n50 %"
      let rendered = NearFieldReadout.format(title, statistics: statistics)
      #expect(rendered == "Reading\n50 %\n10 B  1.0 s")
      let drawing = OSAllocatedUnfairLock(initialState: [String]())
      let draw: @Sendable (String) -> Void = { text in drawing.withLock { $0.append(text) } }
      let failure = "Card removed"
      let readout = NearFieldReadout()
      readout.update(title, measurement: measurement, draw: draw)
      readout.update(failure, measurement: measurement, draw: draw)
      readout.stop()
      readout.update(title, measurement: measurement, draw: draw)
      readout.stop()
      let lines = drawing.withLock { $0 }
      #expect(lines.first?.contains("50 %") == true)
      #expect(lines.last == failure)
    }
  }
#endif

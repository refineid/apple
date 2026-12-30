// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  /// The live error list stays available without interrupting the current screen.
  @Suite
  @MainActor
  internal struct DevErrorModelTests {
    private enum Fixture {
      static let many = 5
    }

    /// Counts the arrivals a model announces.
    @MainActor
    private final class ArrivalCounter {
      var count = 0
    }

    private static func entry(_ index: Int) -> DevErrorLog.Entry {
      DevErrorLog.Entry(
        identifier: UUID(),
        date: Date(timeIntervalSinceReferenceDate: TimeInterval(index)),
        source: .app,
        message: "error \(index)",
        occurrences: 1)
    }

    @Test
    internal func aNewErrorStaysBehindTheMenu() {
      let model = DevErrorModel()
      model.take([Self.entry(0)])
      #expect(!model.isListShown)
      #expect(model.entries.count == 1)
    }

    @Test
    internal func incomingErrorsKeepAnOpenListCurrent() {
      let model = DevErrorModel()
      let first = Self.entry(0)
      model.take([first])
      model.isListShown = true
      model.take([first, Self.entry(1)])
      #expect(model.isListShown)
      #expect(model.entries.count == 2)
    }

    @Test
    internal func theNewestErrorComesFirstAndEveryErrorIsListed() {
      let model = DevErrorModel()
      let stored = (0..<Fixture.many).map(Self.entry)
      model.take(stored)
      #expect(model.entries.map(\.identifier) == stored.reversed().map(\.identifier))
    }

    @Test
    internal func onlyANewErrorIsAnnounced() {
      let model = DevErrorModel()
      let arrivals = ArrivalCounter()
      model.onArrival = { arrivals.count += 1 }
      let first = Self.entry(0)
      model.take([first])
      model.take([first])
      #expect(arrivals.count == 1)
      model.take([first, Self.entry(1)])
      let afterSecond = arrivals.count
      model.take([])
      #expect(afterSecond == 1 + 1)
      #expect(arrivals.count == afterSecond)
    }

    @Test
    internal func theTranscriptReadsOldestFirst() {
      let model = DevErrorModel()
      let stored = (0..<Fixture.many).map(Self.entry)
      model.take(stored)
      #expect(
        model.transcript == DevErrorLog.transcript(of: stored, timeZone: .current))
    }

    @Test
    internal func clearingEmptiesAndClosesTheList() {
      let model = DevErrorModel()
      model.take([Self.entry(0)])
      model.isListShown = true
      model.clear()
      #expect(model.entries.isEmpty)
      #expect(!model.isListShown)
    }

    @Test
    internal func aTestRunRecordsNothing() {
      #expect(!DevErrorLog.isRecording)
      #expect(!DevErrorModel.isEnabled)
    }
  }
#endif

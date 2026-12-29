// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && REFINEID_LOCAL_CARD && os(iOS)

  import CardCore
  import Foundation

  /// Report advertised protocols and time the selected PACE suite on one hold.
  ///
  /// The DEBUG probe uses the same validated selection as login.
  internal enum CardCapabilityProbe {
    /// Reads the advertised capabilities and times one PACE run.
    internal static func run() async -> [String] {
      let session: NearFieldCardSession
      do {
        session = try await NearFieldCardSession.open(showing: .cardStatus)
      } catch {
        return ["No NFC field available"]
      }
      defer { session.end() }
      let sheet = session.meter(.cardStatus)
      return await Self.onCardQueue {
        Self.measure(session: session, sheet: sheet)
      }
    }

    /// The whole measurement, inside the card's exclusive session; the
    /// sheet finishes only when PACE completed.
    private static func measure(
      session: NearFieldCardSession,
      sheet: NearFieldSheet
    ) -> [String] {
      do {
        return try session.withCardSession(sheet: sheet) { channel in
          try Self.report(session: session, channel: channel, sheet: sheet)
        }
      } catch {
        sheet.fail(at: nil)
        return ["Card session failed"]
      }
    }

    private static func report(
      session: NearFieldCardSession, channel: SmartCardChannel, sheet: NearFieldSheet
    ) throws -> [String] {
      let candidate = DebugPaceCard(answerToReset: session.answerToReset)
      let started = ContinuousClock.now
      let file = try CardOperations(channel: channel).readCardAccessFile()
      let elapsed = Self.since(started)
      var lines = ["EF.CardAccess (\(file.entries.count) entries, read in \(elapsed) ms)"]
      lines += file.entries.map { "  " + $0.summary }
      guard let access = try? CardAccess(file: file) else {
        sheet.fail(at: .secureChannel)
        return lines + ["PACE skipped because EF.CardAccess was malformed"]
      }
      guard let suite = access.genericMappingSuite else {
        sheet.fail(at: .secureChannel)
        return lines + ["No supported PACE suite advertised"]
      }
      lines.append("Selected " + suite.summary)
      guard
        let accessNumber = candidate?.selectedNumber(
          in: .phone,
          currentAnswer: { session.originalCardIsPresent ? session.answerToReset : nil },
          selected: PrimeStore.selectedContactless(lookupID:))
      else {
        sheet.fail(at: .secureChannel)
        return lines + ["PACE skipped. This field has no eligible personal registration."]
      }
      let report = DebugPaceCard.measure(channel: channel, suite: suite, number: accessNumber)
      if report.succeeded {
        sheet.finish()
      } else {
        sheet.fail(at: .secureChannel)
      }
      return lines + report.lines
    }

    /// Milliseconds since `instant`, in the trace's own format.
    private static func since(_ instant: ContinuousClock.Instant) -> String {
      TraceTiming.milliseconds(instant.duration(to: ContinuousClock.now))
    }

    /// Runs one blocking card exchange off the cooperative pool.
    private static func onCardQueue(
      _ body: @escaping @Sendable () -> [String]
    ) async -> [String] {
      await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          continuation.resume(returning: body())
        }
      }
    }
  }

#endif

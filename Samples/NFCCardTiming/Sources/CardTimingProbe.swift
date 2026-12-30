// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CryptoTokenKit
  import Foundation
  import UIKit

  /// Times a contactless card's PACE computations in an NFC field this
  /// app holds through CryptoTokenKit.
  ///
  /// One run opens the system NFC slot, waits for a card, takes its
  /// session, sends the commands in ``PaceTimingCommand/sequence`` and
  /// records what the card took to answer each, then ends the field.
  @MainActor
  internal final class CardTimingProbe: ObservableObject {
    // MARK: Nested Types

    /// Shared with the standalone timing sample, which has no app dependencies.
    @MainActor
    internal final class CardTimingProgress {
      private static let refreshMilliseconds = 250
      private static let interval = Duration.milliseconds(refreshMilliseconds)
      private static let complete = 100
      private let start = ContinuousClock.now
      internal var completed = 0
      internal var received = 0
      internal var title = CardTimingProbe.holdMessage

      internal var message: String {
        let percent = completed * Self.complete / PaceTimingCommand.sequence.count
        let seconds = String(format: "%.1f", start.duration(to: .now) / .seconds(1))
        return "\(title)\n\(percent) %  \(received) B  \(seconds) s"
      }

      internal func ticker(for session: TKSmartCardSlotNFCSession) -> Task<Void, Never> {
        Task {
          while !Task.isCancelled {
            try? await Task.sleep(for: Self.interval)
            guard !Task.isCancelled else { return }
            try? session.update(message: message)
          }
        }
      }
    }

    internal struct Exchange: Sendable {
      internal let identifier = UUID()
      internal let name: String
      internal let statusWord: String
      internal let received: Int
      internal let milliseconds: Double
    }

    internal struct Run: Sendable {
      internal let identifier = UUID()
      internal let started: Date
      internal let conditions: String
      internal let cardArrivalMilliseconds: Double
      internal let exchanges: [Exchange]
      internal let fieldMilliseconds: Double
      internal let outcome: String
    }

    // MARK: Static Properties

    internal static let holdMessage = "Hold the card on the top back of the phone."
    private static let foundMessage = "Card found. Keep it still."
    private static let doneMessage = "Done. You can lift the card."

    /// How long a run waits for a card after the sheet appears.
    private static let arrivalBudgetSeconds = 20
    private static let arrivalPollMilliseconds = 50
    private static let arrivalBudget: Duration = .seconds(arrivalBudgetSeconds)
    private static let arrivalPoll: Duration = .milliseconds(arrivalPollMilliseconds)

    /// What this phone is, for the report: model identifier and OS build.
    internal static let device: String = {
      var systemInfo = utsname()
      uname(&systemInfo)
      let model = withUnsafeBytes(of: &systemInfo.machine) { raw in
        String(bytes: raw.prefix { $0 != 0 }, encoding: .utf8) ?? UIDevice.current.model
      }
      return "\(model) iOS \(UIDevice.current.systemVersion)"
    }()

    /// Record the phone's power and thermal conditions at the start of each run.
    private static var conditions: String {
      let thermal: String
      switch ProcessInfo.processInfo.thermalState {
      case .nominal:
        thermal = "thermal nominal"
      case .fair:
        thermal = "thermal fair"
      case .serious:
        thermal = "thermal serious"
      case .critical:
        thermal = "thermal critical"
      @unknown default:
        thermal = "thermal unknown"
      }
      let power = ProcessInfo.processInfo.isLowPowerModeEnabled ? "low power mode" : "full power"
      UIDevice.current.isBatteryMonitoringEnabled = true
      let battery: String
      switch UIDevice.current.batteryState {
      case .charging, .full:
        battery = "charging"
      case .unplugged:
        battery = "on battery"
      case .unknown:
        battery = "battery unknown"
      @unknown default:
        battery = "battery unknown"
      }
      return "\(thermal), \(power), \(battery)"
    }

    // MARK: Properties

    @Published internal private(set) var runs: [Run] = []
    @Published internal private(set) var isRunning = false

    // MARK: Functions

    private static func measure() async -> Run {
      let started = Date()
      let state = conditions
      let opened = ContinuousClock.now
      func finished(arrival: Double, exchanges: [Exchange], outcome: String) -> Run {
        Run(
          started: started,
          conditions: state,
          cardArrivalMilliseconds: arrival,
          exchanges: exchanges,
          fieldMilliseconds: milliseconds(since: opened),
          outcome: outcome)
      }
      guard let manager = TKSmartCardSlotManager.default else {
        return finished(arrival: 0, exchanges: [], outcome: "no slot manager")
      }
      let session: TKSmartCardSlotNFCSession
      do {
        session = try await openSlot(manager)
      } catch {
        return finished(arrival: 0, exchanges: [], outcome: "slot refused: \(error)")
      }
      let progress = CardTimingProgress()
      let timer = progress.ticker(for: session)
      defer {
        timer.cancel()
        session.end()
      }
      guard let name = session.slotName, let slot = manager.slotNamed(name) else {
        return finished(arrival: 0, exchanges: [], outcome: "slot not listed")
      }
      guard let card = await waitForCard(in: slot, named: name, from: manager) else {
        return finished(arrival: 0, exchanges: [], outcome: "card never arrived")
      }
      let arrival = milliseconds(since: opened)
      progress.title = foundMessage
      try? session.update(message: progress.message)
      do {
        try await beginSession(card)
      } catch {
        return finished(arrival: arrival, exchanges: [], outcome: "session refused: \(error)")
      }
      let (exchanges, outcome) = await exchange(
        with: card, in: slot, telling: session, progress: progress)
      card.endSession()
      if progress.completed == PaceTimingCommand.sequence.count {
        progress.title = doneMessage
        try? session.update(message: progress.message)
      }
      return finished(arrival: arrival, exchanges: exchanges, outcome: outcome)
    }

    /// Sends the sequence and times each answer, stopping at the first
    /// command the field does not carry.
    private static func exchange(
      with card: TKSmartCard,
      in slot: TKSmartCardSlot,
      telling session: TKSmartCardSlotNFCSession,
      progress: CardTimingProgress
    ) async -> ([Exchange], String) {
      var exchanges: [Exchange] = []
      for command in PaceTimingCommand.sequence {
        progress.title = command.name
        try? session.update(message: progress.message)
        let sent = ContinuousClock.now
        do {
          let response = try await transmit(card, command.apdu)
          let elapsed = milliseconds(since: sent)
          let status = statusWord(of: response)
          exchanges.append(
            Exchange(
              name: command.name,
              statusWord: status,
              received: response.count,
              milliseconds: elapsed))
          progress.received += response.count
          guard status == "9000" else {
            try? session.update(message: progress.message)
            return (exchanges, "card refused \(command.name)")
          }
          progress.completed += 1
        } catch {
          exchanges.append(
            Exchange(
              name: command.name,
              statusWord: "error \((error as NSError).code)",
              received: 0,
              milliseconds: milliseconds(since: sent)))
          return (exchanges, "field lost during \(command.name), slot state \(slot.state.rawValue)")
        }
      }
      return (exchanges, "completed")
    }

    private static func openSlot(
      _ manager: TKSmartCardSlotManager
    ) async throws -> TKSmartCardSlotNFCSession {
      try await withCheckedThrowingContinuation { continuation in
        manager.createNFCSlot(message: CardTimingProgress().message) { session, error in
          if let session {
            continuation.resume(returning: session)
          } else {
            continuation.resume(throwing: error ?? TKError(.objectNotFound))
          }
        }
      }
    }

    /// Polls until the slot validates a card, or the sheet is gone, or
    /// the budget is spent.
    private static func waitForCard(
      in slot: TKSmartCardSlot, named name: String, from manager: TKSmartCardSlotManager
    ) async -> TKSmartCard? {
      let deadline = ContinuousClock.now + arrivalBudget
      while ContinuousClock.now < deadline {
        if slot.state == .validCard, let card = slot.makeSmartCard() {
          return card
        }
        if manager.slotNamed(name) == nil {
          return nil
        }
        try? await Task.sleep(for: arrivalPoll)
      }
      return nil
    }

    private static func beginSession(_ card: TKSmartCard) async throws {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        card.beginSession { began, error in
          if began {
            continuation.resume()
          } else {
            continuation.resume(throwing: error ?? TKError(.communicationError))
          }
        }
      }
    }

    private static func transmit(_ card: TKSmartCard, _ apdu: Data) async throws -> Data {
      try await withCheckedThrowingContinuation { continuation in
        card.transmit(apdu) { response, error in
          if let response {
            continuation.resume(returning: response)
          } else {
            continuation.resume(throwing: error ?? TKError(.communicationError))
          }
        }
      }
    }

    private static func statusWord(of response: Data) -> String {
      response.suffix(PaceTimingValues.statusWordLength)
        .map { String(format: "%02X", $0) }
        .joined()
    }

    private static func milliseconds(since instant: ContinuousClock.Instant) -> Double {
      instant.duration(to: .now) / .milliseconds(1)
    }

    internal func run() async {
      guard !isRunning else { return }
      isRunning = true
      let run = await Self.measure()
      runs.append(run)
      isRunning = false
    }

    internal func clear() {
      runs.removeAll()
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG

  import CardCore
  import Foundation

  /// Live reader/NFC proof that never retains or prints a credential.
  internal enum DebugCardManagementProbe {
    private struct Configuration {
      let transport: CardMaintenance.Transport
      let pin1: String
      let pin2: String
      let temporaryPin1: String
      let temporaryPin2: String
      let can: CardAccessNumber?
    }

    private static let pin1Key = "REFINEID_MANAGEMENT_PIN1"
    private static let pin2Key = "REFINEID_MANAGEMENT_PIN2"
    private static let temporaryPin1Key = "REFINEID_MANAGEMENT_TEMP_PIN1"
    private static let temporaryPin2Key = "REFINEID_MANAGEMENT_TEMP_PIN2"

    #if os(macOS)
      /// Debug scenes have no status view to populate the selection.
      @MainActor
      internal static func readerRequest() async -> CardRequest? {
        let presence = CardPresence.shared
        let registry = DocumentRegistry.shared
        let deadline = ContinuousClock.now.advanced(by: ActivationWatch.settleLimit)
        let poll = Duration.milliseconds(100)
        var original: DocumentRegistry.SoleReader?
        while !Task.isCancelled, ContinuousClock.now < deadline {
          LoginIdentityModel.shared.refresh()
          if let original, !registry.accepts(original) { return nil }
          if presence.hasCompletedInitialScan, let reader = registry.soleReader {
            original = reader
            if !registry.publishedIDs.isEmpty {
              await CardSelection.shared.reload()
              let request = CardRequest()
              guard registry.accepts(reader), request.isCurrent,
                CardSelection.shared.requestDocument == reader.document, request.retries != nil
              else { return nil }
              return request
            }
          }
          try? await Task.sleep(for: poll)
        }
        return nil
      }
    #endif

    internal static func run() async -> Bool {
      guard let configuration = configuration() else {
        DebugConsole.emit("management probe: transport and PIN environment are required")
        return false
      }
      #if os(macOS)
        guard let request = await readerRequest() else { return false }
      #else
        let request = await CardRequest(transport: configuration.transport)
      #endif
      return await CardRequest.$current.withValue(request) {
        await run(configuration)
      }
    }

    private static func run(_ configuration: Configuration) async -> Bool {
      DebugConsole.emit(
        "=== card management probe (\(configuration.transport.rawValue)) ==="
      )
      guard
        let initial = await CardMaintenance.snapshot(
          transport: configuration.transport,
          cardAccessNumber: configuration.can
        )
      else {
        DebugConsole.emit("initial card read: failed")
        return false
      }
      DebugConsole.emit("initial card read: succeeded")
      if let needs = initial.activationNeeds {
        DebugConsole.emit(
          "activation needed: PIN 1 \(needs.pin1), PIN 2 \(needs.pin2)"
        )
      } else {
        DebugConsole.emit("activation classification: unavailable")
        await diagnoseActivationClassification(
          transport: configuration.transport,
          can: configuration.can
        )
      }
      guard
        await changeAndRestorePin1(
          current: configuration.pin1,
          temporary: configuration.temporaryPin1,
          transport: configuration.transport,
          can: configuration.can
        )
      else {
        return false
      }
      guard
        await changeAndRestorePin2(
          current: configuration.pin2,
          temporary: configuration.temporaryPin2,
          transport: configuration.transport,
          can: configuration.can
        )
      else {
        return false
      }
      DebugConsole.emit("=== card management probe complete ===")
      return true
    }

    private static func configuration() -> Configuration? {
      guard
        let transport = selectedTransport(),
        let pin1 = environment(pin1Key),
        let pin2 = environment(pin2Key),
        let temporaryPin1 = environment(temporaryPin1Key),
        let temporaryPin2 = environment(temporaryPin2Key)
      else {
        return nil
      }
      return Configuration(
        transport: transport,
        pin1: pin1,
        pin2: pin2,
        temporaryPin1: temporaryPin1,
        temporaryPin2: temporaryPin2,
        can: CardCredentialStore.cardAccessNumber()
      )
    }

    /// The diagnosis reports its own failures in its lines; the meter
    /// finishes whenever the card answered.
    private static func failedStep(of _: [String]) -> NearFieldStep? {
      nil
    }

    private static func diagnoseActivationClassification(
      transport: CardMaintenance.Transport,
      can: CardAccessNumber?
    ) async {
      let lines = await CardMaintenance.onCard(
        transport: transport,
        opener: .cardAccessNumber(can),
        operation: .cardStatus,
        failedStep: Self.failedStep(of:)
      ) { operations -> [String] in
        do {
          let certificate = try operations.readCertificate(.authentication)
          let facts = CertificateFacts(der: certificate)
          let activation = operations.activationClassification(
            authenticationCertificate: certificate
          )
          return [
            "activation certificate read: \(certificate.count) bytes",
            "activation certificate DER parse: \(facts == nil ? "failed" : "succeeded")",
            "activation classification: \(activation.map { String(describing: $0) } ?? "none")",
          ]
        } catch {
          return ["activation certificate read: failed (\(type(of: error)))"]
        }
      }
      for line in lines ?? ["activation diagnostic session: failed"] {
        DebugConsole.emit(line)
      }
    }

    private static func changeAndRestorePin1(
      current: String,
      temporary: String,
      transport: CardMaintenance.Transport,
      can: CardAccessNumber?
    ) async -> Bool {
      let changed = await CardMaintenance.changePin1(
        current: current,
        new: temporary,
        transport: transport,
        cardAccessNumber: can
      )
      DebugConsole.emit("PIN 1 change: \(name(changed.outcome))")
      guard changed.outcome == .success else { return false }
      let restored = await CardMaintenance.changePin1(
        current: temporary,
        new: current,
        transport: transport,
        cardAccessNumber: can
      )
      DebugConsole.emit("PIN 1 restore: \(name(restored.outcome))")
      return restored.outcome == .success
    }

    private static func changeAndRestorePin2(
      current: String,
      temporary: String,
      transport: CardMaintenance.Transport,
      can: CardAccessNumber?
    ) async -> Bool {
      let changed = await CardMaintenance.changePin2(
        current: current,
        new: temporary,
        transport: transport,
        cardAccessNumber: can
      )
      DebugConsole.emit("PIN 2 change: \(name(changed.outcome))")
      guard changed.outcome == .success else { return false }
      let restored = await CardMaintenance.changePin2(
        current: temporary,
        new: current,
        transport: transport,
        cardAccessNumber: can
      )
      DebugConsole.emit("PIN 2 restore: \(name(restored.outcome))")
      return restored.outcome == .success
    }

    private static func selectedTransport() -> CardMaintenance.Transport? {
      let arguments = ProcessInfo.processInfo.arguments
      guard
        let flag = arguments.firstIndex(of: DebugLaunchMode.managementProbe.rawValue),
        arguments.index(after: flag) < arguments.endIndex
      else {
        return nil
      }
      return CardMaintenance.Transport(
        rawValue: arguments[arguments.index(after: flag)]
      )
    }

    private static func environment(_ name: String) -> String? {
      guard
        let value = ProcessInfo.processInfo.environment[name],
        !value.isEmpty,
        value.allSatisfy(\.isNumber)
      else {
        return nil
      }
      return value
    }

    private static func name(_ outcome: CardMaintenance.Outcome) -> String {
      if case .rejected(let remaining) = outcome {
        return "rejected with \(remaining.attemptsRemaining) attempts remaining"
      }
      if case .floorRefused = outcome {
        return "refused by retry floor"
      }
      switch outcome {
      case .success:
        return "succeeded"

      case .alreadyActivated:
        return "already activated"

      case .invalidated:
        return "invalidated"

      case .invalidEntry:
        return "invalid local entry"

      case .noCard:
        return "no card"

      case .pin2ChangeRequired:
        return "PIN 2 change required"

      case .pinBlocked:
        return "blocked"

      case .failed, .floorRefused, .rejected:
        return "failed"
      }
    }
  }

#endif

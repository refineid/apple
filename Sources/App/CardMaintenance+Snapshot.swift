// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import CryptoTokenKit
  import Dispatch
  import Foundation

  extension CardMaintenance {
    /// The first wireless connection, classified for activation by the
    /// card's reference numbering and authentication certificate.
    ///
    /// With `readsPinLengths`, which only card management asks for, the
    /// snapshot also carries the PIN lengths the card accepts, and a card
    /// whose lengths cannot be read is a failed connection. Unknown state
    /// is a failed connection, never evidence that the card is activated.
    internal static func connectionSnapshot(
      cardAccessNumber: String?,
      readsPinLengths: Bool
    ) async -> ConnectionSnapshotResult {
      if await DemoMode.shared.isActive, let cardAccessNumber {
        guard let number = CardAccessNumber(digits: cardAccessNumber) else {
          return .wrongCardAccessNumber
        }
        return await DemoMode.shared.connectionSnapshot(cardAccessNumber: number)
      }
      return await connectionSnapshot(
        route: DocumentRegistry.shared.sessionRoute,
        cardAccessNumber: cardAccessNumber, readsPinLengths: readsPinLengths)
    }

    internal static func connectionSnapshot(
      route: CardSessionRoute, cardAccessNumber: String?, readsPinLengths: Bool
    ) async -> ConnectionSnapshotResult {
      guard await route.isCurrent else { return .failed }
      if case .reader(let choice) = route {
        return await RappReaderSessionHolder.shared.withLocalReader { handoff in
          guard await route.isCurrent,
            let candidate = await DocumentRegistry.shared.candidate(for: choice.document),
            !handoff.isCancelled
          else { return .failed }
          let result = await readerConnectionSnapshot(
            candidate, cardAccessNumber: cardAccessNumber, readsPinLengths: readsPinLengths)
          return await route.isCurrent ? result : .failed
        } ?? .failed
      }
      guard let cardAccessNumber else { return .failed }
      guard SupportedCardTransports.offersNearField else { return .failed }
      let held: NearFieldCardSession
      do {
        held = try await NearFieldCardSession.open(showing: .cardStatus)
      } catch {
        return .failed
      }
      defer { held.end() }
      let monitor = await DocumentRegistry.shared.routeMonitor
      let sheet = held.meter(.cardStatus)
      return await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          let answer = try? held.withCardSession(sheet: sheet) {
            channel -> ConnectionSnapshotResult in
            guard monitor.permits(route) else { return .failed }
            let result = snapshotFromChannel(
              channel, cardAccessNumber: cardAccessNumber, readsPinLengths: readsPinLengths,
              sheet: sheet)
            guard case .connected(var snapshot) = result else { return result }
            snapshot.answerToReset = held.answerToReset
            return .connected(snapshot)
          }
          guard monitor.permits(route) else {
            sheet.fail(at: nil)
            continuation.resume(returning: .failed)
            return
          }
          if case .connected = answer {
            sheet.finish()
          } else {
            sheet.fail(at: nil)
          }
          continuation.resume(returning: answer ?? .failed)
        }
      }
    }

    private static func readerConnectionSnapshot(
      _ candidate: UncheckedCard, cardAccessNumber: String?, readsPinLengths: Bool
    ) async -> ConnectionSnapshotResult {
      await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          let answer = try? SmartCardChannel(candidate.card).withSession { channel in
            snapshotFromChannel(
              channel, cardAccessNumber: cardAccessNumber, readsPinLengths: readsPinLengths,
              sheet: nil)
          }
          continuation.resume(returning: answer ?? .failed)
        }
      }
    }

    /// The snapshot read over `channel`; `sheet`, when the phone's own
    /// antenna holds the card, moves past the secure channel once it is
    /// open.
    private static func snapshotFromChannel(
      _ channel: SmartCardChannel,
      cardAccessNumber: String?,
      readsPinLengths: Bool,
      sheet: NearFieldSheet?
    ) -> ConnectionSnapshotResult {
      do {
        let operations = try connectionOperations(
          over: channel,
          cardAccessNumber: cardAccessNumber)
        sheet?.channelOpened()
        guard let activation = operations.activationClassification() else {
          return .failed
        }
        guard let needs = try operations.activationNeeds(for: activation) else { return .failed }
        let report = try? operations.probeCredentials()
        var pinLengths: CardPinLengths?
        if readsPinLengths {
          guard let read = try? operations.readCardPinLengths() else { return .failed }
          pinLengths = read
        }
        return .connected(
          Snapshot(
            report: report,
            activationNeeds: needs,
            activation: activation,
            pinLengths: pinLengths))
      } catch ConnectionFailure.wrongCardAccessNumber {
        return .wrongCardAccessNumber
      } catch {
        return .failed
      }
    }

    #if DEBUG
      internal static func debugActivationSignals() async -> DebugModeReport {
        guard let cardAccessNumber = CardCredentialStore.accessNumberForOperation() else {
          return DebugModeReport(
            lines: ["activation-probe: no card access number stored"],
            succeeded: false)
        }
        guard SupportedCardTransports.offersNearField else {
          return DebugModeReport(
            lines: ["activation-probe: near-field transport unavailable"],
            succeeded: false)
        }
        let held: NearFieldCardSession
        do {
          held = try await NearFieldCardSession.open(showing: .cardStatus)
        } catch {
          return DebugModeReport(
            lines: ["activation-probe: NFC session did not open"],
            succeeded: false)
        }
        defer { held.end() }
        let sheet = held.meter(.cardStatus)
        return await withCheckedContinuation { continuation in
          DispatchQueue.global(qos: .userInitiated).async {
            let report = try? held.withCardSession(sheet: sheet) { channel -> DebugModeReport in
              debugReportFromChannel(
                channel, cardAccessNumber: cardAccessNumber, sheet: sheet)
            }
            if report?.succeeded == true {
              sheet.finish()
            } else {
              sheet.fail(at: nil)
            }
            continuation.resume(
              returning: report.flatMap(\.self)
                ?? DebugModeReport(
                  lines: ["activation-probe: card session unavailable"],
                  succeeded: false))
          }
        }
      }

      private static func debugReportFromChannel(
        _ channel: SmartCardChannel,
        cardAccessNumber: String,
        sheet: NearFieldSheet
      ) -> DebugModeReport {
        do {
          let operations = try connectionOperations(
            over: channel,
            cardAccessNumber: cardAccessNumber)
          sheet.channelOpened()
          let activation = operations.activationClassification()
          let pin1Record = try? operations.readPinChangeRecord(role: .pin1)
          let pin2Record = try? operations.readPinChangeRecord(role: .pin2)
          let pin1Probe = try? operations.probeRetryCounter(role: .pin1)
          let pin2Probe = try? operations.probeRetryCounter(role: .pin2)
          let selectedScheme = activation?.scheme
          let pin1Readiness = selectedScheme.map { scheme in
            ActivationPreflight.evaluate(
              scheme: scheme,
              probe: pin1Probe,
              changeRecord: pin1Record ?? .unreadable)
          }
          let pin2Readiness = selectedScheme.map { scheme in
            ActivationPreflight.evaluate(
              scheme: scheme,
              probe: pin2Probe,
              changeRecord: pin2Record ?? .unreadable)
          }
          return DebugModeReport(
            lines: [
              "activation-probe: classification \(String(describing: activation))",
              "activation-probe: PIN1 changed \(String(describing: pin1Record))",
              "activation-probe: PIN2 changed \(String(describing: pin2Record))",
              "activation-probe: PIN1 probe \(String(describing: pin1Probe))",
              "activation-probe: PIN2 probe \(String(describing: pin2Probe))",
              "activation-probe: PIN1 readiness \(String(describing: pin1Readiness))",
              "activation-probe: PIN2 readiness \(String(describing: pin2Readiness))",
            ],
            succeeded: selectedScheme != nil)
        } catch {
          return DebugModeReport(
            lines: ["activation-probe: card session failed: \(error)"],
            succeeded: false)
        }
      }
    #endif
  }
#else
  extension CardMaintenance {
    internal static func connectionSnapshot(
      cardAccessNumber _: String,
      readsPinLengths _: Bool
    ) async -> ConnectionSnapshotResult {
      await withCheckedContinuation { continuation in
        continuation.resume(returning: .failed)
      }
    }
  }
#endif

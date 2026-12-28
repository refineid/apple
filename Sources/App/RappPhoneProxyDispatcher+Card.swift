// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine
  import UIKit

  /// What the dispatcher asks of the card, and what it answers without one.
  extension RappPhoneProxyDispatcher {
    @MainActor private static var selectedAuthentication: Data? {
      DocumentRegistry.shared.servedDocument(on: RappCardRoute.current)?.certificates.auth?.leafDER
    }

    internal func executeSafeRead(
      operationID: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      coordinator: RappConnectionCoordinator
    ) async {
      switch operation.kind {
      case .inspectCard:
        await inspect(operationID: operationID, coordinator: coordinator)

      case .readIdentity:
        await readIdentity(operationID: operationID, coordinator: coordinator)

      case .readSignatureCertificate:
        await readQualifiedLeaf(operationID: operationID, coordinator: coordinator)

      case .readAuthenticationCertificate:
        await fulfillCertificateRead(operationID: operationID, coordinator: coordinator)

      case .readTravel, .browserAuthenticate, .webEidAuthenticate, .signDocument,
        .batchSignDocuments:
        await invalid(operationID, coordinator: coordinator)
      }
    }

    private func fulfillCertificateRead(
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      let isReader = RappCardRoute.current.usesReader

      if !isReader, let cachedDER = await Self.selectedAuthentication {
        await completeCertificate(
          operationID: operationID, der: cachedDER, coordinator: coordinator)
        return
      }

      guard
        await holderReady(operationID: operationID, coordinator: coordinator, reportsProgress: true)
      else {
        try? await coordinator.cardError(operationID: operationID)
        return
      }
      let accessNumber = resolvedCardAccessNumber(isReader: isReader)
      let outcome = await RappCardExecutor.readCertificate(
        cardAccessNumber: accessNumber, observeSigning: nil)

      #if DEBUG
        HolderTrace.say(session: traceOrdinal, "fulfillCertificateRead outcome: \(outcome)")
      #endif
      await finishRead(outcome, operationID: operationID, coordinator: coordinator)
    }

    private func completeCertificate(
      operationID: RappOperationIdentifier,
      der: Data,
      coordinator: RappConnectionCoordinator
    ) async {
      do {
        try await coordinator.completeCertificate(operationID: operationID, der: der)
      } catch {
        await coordinator.close()
      }
    }

    /// Runs the one approved card command; a PIN the card refused is asked
    /// for again on the phone while the retry floor allows (RAPP v26.12.28
    /// §10.2), and the requester learns only the outcome.
    internal func executeCardCommand(
      operationID: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      coordinator: RappConnectionCoordinator
    ) async {
      if let request = operation.travel {
        await executeTravel(request, operationID: operationID, coordinator: coordinator)
        return
      }
      OperationPhaseTrace.begin()
      guard
        await holderReady(operationID: operationID, coordinator: coordinator, reportsProgress: true)
      else {
        try? await coordinator.cardError(operationID: operationID)
        return
      }
      let isReader = RappCardRoute.current.usesReader
      let accessNumber = resolvedCardAccessNumber(isReader: isReader)
      if operation.kind == .batchSignDocuments {
        await executeBatch(
          operationID: operationID, operation: operation, accessNumber: accessNumber,
          coordinator: coordinator)
        return
      }
      #if DEBUG
        HolderTrace.say(
          session: traceOrdinal, "card read starting: \(operation.kind), isReader: \(isReader)")
      #endif
      while true {
        guard
          let outcome = await signingOutcome(
            operationID: operationID, operation: operation, accessNumber: accessNumber)
        else {
          #if DEBUG
            HolderTrace.say(session: traceOrdinal, "signingOutcome returned nil")
          #endif
          await invalid(operationID, coordinator: coordinator)
          return
        }
        #if DEBUG
          HolderTrace.say(session: traceOrdinal, "card read outcome: \(outcome)")
        #endif
        switch await askAgainAfterRefusedPin(
          outcome, operationID: operationID, operation: operation, coordinator: coordinator)
        {
        case .askedAgain:
          continue

        case .declined:
          return

        case .outcomeStands:
          await finishSignature(
            outcome, operationID: operationID, operation: operation, coordinator: coordinator)
          return
        }
      }
    }

    /// What the card answered, or nothing when this operation is not one the
    /// card signs for.
    ///
    /// A document signature consumes the PIN2 held for the operation, so it
    /// is taken here and not before: an operation that never reaches the card
    /// leaves the PIN2 where it was.
    private func signingOutcome(
      operationID: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      accessNumber: String?
    ) async -> RappCardExecutor.Outcome? {
      guard let keyProfile = operation.keyProfile, let algorithm = operation.algorithm else {
        return nil
      }
      switch operation.kind {
      case .browserAuthenticate, .webEidAuthenticate:
        guard let pin1 = pin1ByOperation.removeValue(forKey: operationID) else { return nil }
        guard
          operation.kind == .browserAuthenticate
            || (pin1.isFreshEntry && operation.certificate != nil
              && credentialCancellations[operationID] != nil)
        else { return nil }
        if operation.kind == .webEidAuthenticate, !RappCardRoute.current.usesReader,
          registrations[operationID]?.isCurrent != true
        {
          return nil
        }
        let startingEpoch = HeldPin1.shared.epoch
        let authOutcome = await RappCardExecutor.browserAuthentication(
          RappCardExecutor.SignParameters(
            cardAccessNumber: accessNumber,
            pin: pin1,
            keyProfile: keyProfile,
            algorithm: algorithm,
            digest: operation.digest, expectedLeaf: operation.certificate,
            cancellation: credentialCancellations[operationID], login: registrations[operationID])
        )
        HeldPin1.shared.settle(
          authOutcome.pin1Settlement(spending: pin1, for: operation.kind),
          startingEpoch: startingEpoch
        )
        return authOutcome.outcome

      case .signDocument:
        guard let pin2 = pin2ByOperation.removeValue(forKey: operationID),
          let selectedSigningOffer, let token = credentialCancellations[operationID],
          await MainActor.run(body: {
            PhonePersistentTokenRelay.shared.accepts(selectedSigningOffer)
          })
        else {
          return nil
        }
        return await RappCardExecutor.signDocument(
          RappCardExecutor.SignParameters(
            cardAccessNumber: accessNumber, pin: .pin2(pin2),
            keyProfile: keyProfile, algorithm: algorithm, digest: operation.digest,
            expectedLeaf: selectedSigningOffer.signing, cancellation: token,
            signingOffer: selectedSigningOffer))

      case .inspectCard, .readTravel, .readIdentity, .readAuthenticationCertificate,
        .readSignatureCertificate, .batchSignDocuments:
        return nil
      }
    }

    private func inspect(
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      guard
        await holderReady(operationID: operationID, coordinator: coordinator, reportsProgress: true)
      else {
        try? await coordinator.cardError(operationID: operationID)
        return
      }
      let accessNumber = resolvedCardAccessNumber(isReader: RappCardRoute.current.usesReader)
      switch await CardMaintenance.connectionSnapshot(
        route: RappCardRoute.current,
        cardAccessNumber: accessNumber,
        readsPinLengths: false
      ) {
      case .connected(let snapshot):
        do {
          try await coordinator.completeInspection(
            operationID: operationID, answerToReset: snapshot.answerToReset)
        } catch {
          await coordinator.close()
        }

      case .wrongCardAccessNumber:
        #if DEBUG
          DevErrorLog.report(
            "operation answered operationFailed: card access number rejected", source: .app)
        #endif
        CardCredentialStore.forgetEveryCardAccessNumber()
        try? await coordinator.operationFailed(operationID: operationID)

      case .failed:
        #if DEBUG
          DevErrorLog.report("operation answered cardError: inspection failed", source: .app)
        #endif
        try? await coordinator.cardError(operationID: operationID)
      }
    }

    /// Reuse the current inventory, or ask the holder on a cache miss.
    private func readIdentity(
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      let isReader = RappCardRoute.current.usesReader
      if !isReader, let der = await Self.selectedAuthentication {
        await completeIdentity(der, operationID: operationID, coordinator: coordinator)
        return
      }
      guard
        await holderReady(operationID: operationID, coordinator: coordinator, reportsProgress: true)
      else {
        try? await coordinator.cardError(operationID: operationID)
        return
      }
      let accessNumber = resolvedCardAccessNumber(isReader: isReader)
      let outcome = await RappCardExecutor.readCertificate(
        cardAccessNumber: accessNumber,
        observeSigning: nil
      )
      guard case .result(let der) = outcome else {
        await finishRead(outcome, operationID: operationID, coordinator: coordinator)
        return
      }
      await completeIdentity(der, operationID: operationID, coordinator: coordinator)
    }

    private func completeIdentity(
      _ der: Data,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      guard let facts = CertificateFacts(der: der),
        let name = DistinguishedName.holderName(inName: facts.subjectName),
        let identity = RappOperationDriver.Identity(
          authenticationCertificate: der,
          holderName: name,
          cardID: DistinguishedName.identifier(inName: facts.subjectName) ?? "")
      else {
        await invalid(operationID, coordinator: coordinator)
        return
      }
      do {
        try await coordinator.completeIdentity(operationID: operationID, identity: identity)
      } catch {
        await coordinator.close()
      }
    }

    /// Brings the holder forward before the near-field card is commanded
    /// from the background (CC-69).
    ///
    /// The requester hears `waiting_for_card` while the summons is out and
    /// `card_wait_ended` when it went unanswered. A reader card, an app in
    /// the foreground, or a warm near field under its system sheet, needs
    /// nothing.
    internal func holderReady(
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator,
      reportsProgress: Bool
    ) async -> Bool {
      let (isReader, app) = await MainActor.run {
        (
          RappCardRoute.current.usesReader,
          HolderAttention.AppState(UIApplication.shared.applicationState)
        )
      }
      let fieldWarm = await RappNearFieldSessionHolder.shared.isWarm
      let source: HolderAttention.CardSource = isReader ? .reader : .nearField
      let needed = HolderAttention.needed(for: source, app: app, fieldWarm: fieldWarm)
      #if DEBUG
        HolderTrace.say(
          session: traceOrdinal,
          "holder attention: \(needed), app \(app), field warm \(fieldWarm)")
      #endif
      guard needed == .summon else {
        return true
      }
      #if DEBUG
        HolderTrace.say(
          session: traceOrdinal, "card wanted in the background: summoning the holder")
      #endif
      if reportsProgress {
        try? await coordinator.reportProgress(operationID: operationID, event: .waitingForCard)
      }
      guard await HolderSummons.shared.summon(requester: requesterName, owner: session) else {
        #if DEBUG
          DevErrorLog.report("holder not summoned in time: card error", source: .app)
        #endif
        if reportsProgress {
          try? await coordinator.reportProgress(operationID: operationID, event: .cardWaitEnded)
        }
        return false
      }
      return true
    }

    internal func resolvedCardAccessNumber(isReader: Bool) -> String? {
      guard !isReader, OrganizationCardStore.kind() == .personal else { return nil }
      return PrimeStore.selectedIdentity?.can
    }
  }
#endif

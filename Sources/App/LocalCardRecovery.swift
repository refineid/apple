// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
  import CardCore
  import CryptoTokenKit
  import Foundation

  /// A local holder tied to one insertion without a system token.
  @MainActor
  internal final class LocalCardRecovery {
    internal let retries = LocalRetryState(publication: nil) {
      // A recovered handle has no published token.
    }
    internal let holder: String
    internal let slotName: String
    private let reader = LocalReaderID()
    private let kind: DocumentKind
    private let card: TKSmartCard
    private var removal: NSKeyValueObservation?

    /// Recovery checked activation but did not read a qualified leaf.
    internal var source: DocumentSource? {
      guard card.isValid else { return nil }
      return DocumentSource(
        local: reader, kind: kind, lifecycle: .ready, certificates: nil,
        pinStatus: retries.report.map(PinStatus.init(report:)),
        activation: .alreadyActivated, at: Date())
    }

    private init(card: TKSmartCard, holder: String) {
      let answer = card.slot.atr?.bytes
      kind = DocumentKind(
        model: answer.flatMap(AnswerToReset.init(bytes:))
          .flatMap(FineidCardModel.classify(answerToReset:)))
      self.card = card
      self.slotName = card.slot.name
      self.holder = holder
    }

    nonisolated private static func observeRemoval(
      _ card: TKSmartCard, owner: LocalCardRecovery
    ) -> NSKeyValueObservation {
      card.observe(\.isValid, options: [.initial, .new]) { [weak owner] card, _ in
        guard !card.isValid else { return }
        Task { @MainActor [weak owner] in
          guard let owner else { return }
          ActivationWatch.shared.recoveredCardRemoved(owner)
        }
      }
    }

    internal static func eligible(
      readerNames: [String], claimed: Set<String>, answer: Data
    ) -> Bool {
      guard readerNames.count == 1, let name = readerNames.first else { return false }
      return !claimed.contains(name)
        && CardTransport.transport(forSlotNamed: name) == .reader
        && !AnswerToReset.indicatesContactlessInterface(bytes: answer)
        && CardTypeIdentification.identify(answerToReset: answer) != nil
    }

    private static func availableSlot(_ watcher: TKTokenWatcher) async -> TKSmartCardSlot? {
      guard let manager = TKSmartCardSlotManager.default else { return nil }
      var occupied: [TKSmartCardSlot] = []
      for name in manager.slotNames {
        guard let slot = await manager.getSlot(withName: name) else { return nil }
        if slot.state != .empty { occupied.append(slot) }
      }
      let claimed = Set(watcher.tokenIDs.compactMap { watcher.tokenInfo(forTokenID: $0)?.slotName })
      guard !Task.isCancelled, let slot = occupied.first,
        slot.state == .validCard, let answer = slot.atr?.bytes,
        eligible(readerNames: occupied.map(\.name), claimed: claimed, answer: answer)
      else { return nil }
      return slot
    }

    internal static func read(using watcher: TKTokenWatcher) async -> LocalCardRecovery? {
      guard let slot = await availableSlot(watcher), let inserted = slot.makeSmartCard() else {
        return nil
      }
      let channel = SmartCardChannel(inserted)
      let cancellable = RecoveryChannel(channel)
      let line: String? = await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
          DispatchQueue.global(qos: .utility).async {
            continuation.resume(returning: readHolder(channel, over: cancellable))
          }
        }
      } onCancel: {
        cancellable.cancel()
      }
      guard let line, await availableSlot(watcher)?.name == slot.name,
        !Task.isCancelled, inserted.isValid
      else { return nil }
      return LocalCardRecovery(card: inserted, holder: line)
    }

    nonisolated private static func readHolder(
      _ channel: SmartCardChannel, over cancellable: RecoveryChannel<SmartCardChannel>
    ) -> String? {
      guard !cancellable.isCancelled else { return nil }
      do {
        return try channel.withSession { _ in
          guard !cancellable.isCancelled else { return nil }
          let operations = CardOperations(channel: cancellable)
          try operations.selectCardApplication()
          let certificate = try operations.readCertificate(.authentication)
          guard
            let classification = operations.activationClassification(
              authenticationCertificate: certificate),
            !operations.activationNeeds(scheme: classification.scheme).any
          else { return nil }
          return DistinguishedName.holderLine(fromCertificate: certificate)
        }
      } catch is CancellationError {
        return nil
      } catch {
        #if DEBUG
          DevErrorLog.report("Local recovery: card read failed", source: .app)
        #endif
        return nil
      }
    }

    internal func watchRemoval() {
      removal = Self.observeRemoval(card, owner: self)
    }

    /// Make a separate session object before checking the original handle.
    ///
    /// A replacement in the same slot invalidates the original permanently.
    internal func candidate() -> CardMaintenance.UncheckedCard? {
      guard let next = card.slot.makeSmartCard(), card.isValid else { return nil }
      return CardMaintenance.UncheckedCard(next)
    }
  }
#endif

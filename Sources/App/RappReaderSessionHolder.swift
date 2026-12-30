// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import CryptoTokenKit
  import Foundation
  import UIKit

  /// Holds the attached reader's card session and its selected channel
  /// across remote operations, and opens it before the first request
  /// arrives, so a browser request pays for the PIN and the signature
  /// only.
  ///
  /// The hold follows ``CardSessionHold`` without a session life limit: a
  /// reader keeps its card powered. An idle session ends after
  /// ``CardSessionHold/readerIdleLimitSeconds``. Preparation, operations
  /// and the app's own claim on the reader join one chain, so none cuts
  /// another.
  internal actor RappReaderSessionHolder {
    /// The exclusive card session and the operations over its channel;
    /// the chain hands them to one operation at a time.
    private final class HeldChannel: @unchecked Sendable {
      let choice: DocumentRegistry.SoleReader
      let session: SmartCardChannel.OpenSession
      let operations: CardOperations

      init(
        choice: DocumentRegistry.SoleReader,
        session: SmartCardChannel.OpenSession,
        operations: CardOperations
      ) {
        self.choice = choice
        self.session = session
        self.operations = operations
      }
    }

    /// How opening the reader card ended.
    private enum Opening {
      case opened(HeldChannel)
      case wrongCardAccessNumber
      case failed
    }

    internal static let shared = RappReaderSessionHolder()

    private var heldChannel: HeldChannel?
    private var hold = CardSessionHold(
      sessionLimitSeconds: nil, idleLimitSeconds: CardSessionHold.readerIdleLimitSeconds)
    private var expirationTask: Task<Void, Never>?
    private let credentials = CredentialSessionBox()

    /// Preparation, operations, yields and closes run on this chain.
    private let chain = SerialChain()

    /// The background observation, held for the actor's lifetime.
    private var backgroundObserver: any NSObjectProtocol?

    private init() {
      backgroundObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.didEnterBackgroundNotification,
        object: nil,
        queue: nil
      ) { _ in
        Task { await RappReaderSessionHolder.shared.appBackgrounded() }
      }
    }

    /// The continuous clock the hold's limits are measured on.
    private static func nowMs() -> Int64 {
      Int64(clamping: RappPlatformClock().monotonicMilliseconds())
    }

    @MainActor
    private static func open(
      _ choice: DocumentRegistry.SoleReader, cardAccessNumber: String?
    ) async -> Opening {
      let registry = DocumentRegistry.shared
      guard registry.accepts(choice), let candidate = registry.candidate(for: choice.document)
      else { return .failed }
      let opening = await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          continuation.resume(
            returning: openSession(candidate, choice: choice, cardAccessNumber: cardAccessNumber))
        }
      }
      guard registry.accepts(choice) else {
        if case .opened(let held) = opening { held.session.end() }
        return .failed
      }
      return opening
    }

    private static func openSession(
      _ candidate: CardMaintenance.UncheckedCard,
      choice: DocumentRegistry.SoleReader,
      cardAccessNumber: String?
    ) -> Opening {
      guard let open = try? SmartCardChannel(candidate.card).openSession() else {
        return .failed
      }
      OperationPhaseTrace.mark("slot-session-begun")
      do {
        let operations = try CardMaintenance.connectionOperations(
          over: open.channel,
          cardAccessNumber: cardAccessNumber
        )
        OperationPhaseTrace.mark("pace-done")
        return .opened(HeldChannel(choice: choice, session: open, operations: operations))
      } catch CardMaintenance.ConnectionFailure.wrongCardAccessNumber {
        open.end()
        return .wrongCardAccessNumber
      } catch {
        open.end()
        return .failed
      }
    }

    /// Opens the reader card and selects the application ahead of a
    /// request, behind any operation under way; nothing happens when a
    /// session is held, no reader card is attached, or its token is not
    /// yet published.
    internal func prepare(_ choice: DocumentRegistry.SoleReader) async {
      await chain.run {
        await self.runPrepare(choice)
      }
    }

    /// Runs one remote operation on the reader card behind any operation
    /// under way.
    ///
    /// An expired selection fails on this transport.
    internal func execute(
      choice: DocumentRegistry.SoleReader,
      cardAccessNumber: String?,
      _ operation:
        @escaping @Sendable (
          CardOperations,
          RappNearFieldSessionHolder.Context?
        ) -> RappCardExecutor.Outcome
    ) async -> CardMaintenance.CardSessionResult<RappCardExecutor.Outcome> {
      await chain.run {
        await self.run(choice: choice, cardAccessNumber: cardAccessNumber, operation)
      }
    }

    /// Keep the queue until the local session ends.
    ///
    /// Releasing the hold before the local session opens would let a
    /// competing holder lookup take the reader first.
    internal func withLocalReader<Answer: Sendable>(
      _ operation: @escaping @Sendable (SerialChain.Handoff) async -> Answer?
    ) async -> Answer? {
      await chain.withHandoff(releasing: { await self.endByOwner() }, perform: operation)
    }

    /// Ends the hold once the operation under way has finished.
    internal func close() async {
      await chain.run { await self.endByOwner() }
    }

    internal func cardLeft() async {
      await chain.run {
        await self.releaseDisplacedChannel()
      }
    }

    /// Opens nothing before the card's token is published; its
    /// publication prepares the card instead.
    private func runPrepare(_ choice: DocumentRegistry.SoleReader) async {
      guard await DocumentRegistry.shared.accepts(choice) else { return }
      releaseOtherReader(choice)
      guard heldChannel == nil, ReaderTokenPublication.shared.isPublished else { return }
      guard case .opened(let held) = await Self.open(choice, cardAccessNumber: nil) else { return }
      adopt(held)
      armIdleLimit()
    }

    private func run(
      choice: DocumentRegistry.SoleReader,
      cardAccessNumber: String?,
      _ operation:
        @escaping @Sendable (
          CardOperations,
          RappNearFieldSessionHolder.Context?
        ) -> RappCardExecutor.Outcome
    ) async -> CardMaintenance.CardSessionResult<RappCardExecutor.Outcome> {
      guard await DocumentRegistry.shared.accepts(choice) else { return .failed }
      releaseOtherReader(choice)
      expireIfIdle()
      let held: HeldChannel
      if let current = heldChannel, hold.reusesChannel {
        held = current
      } else {
        end(hold.end(.closedByOwner))
        await ReaderTokenPublication.shared.awaitPublication()
        switch await Self.open(choice, cardAccessNumber: cardAccessNumber) {
        case .opened(let opened):
          adopt(opened)
          held = opened

        case .wrongCardAccessNumber:
          return .wrongCardAccessNumber

        case .failed:
          return .failed
        }
      }
      guard held.choice == choice, await DocumentRegistry.shared.accepts(choice) else {
        endForCardLeft()
        return .failed
      }
      let verdict = hold.startsOperation(nowMs: Self.nowMs())
      if case .end = verdict {
        end(verdict)
        return .failed
      }
      let monitor = await DocumentRegistry.shared.routeMonitor
      let context = RappNearFieldSessionHolder.Context.live(on: credentials, source: .reader) {
        monitor.permits(.reader(choice))
      }
      let outcome: RappCardExecutor.Outcome = await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          guard context.permits() else {
            continuation.resume(returning: .refusedBeforeCredentialTransmit(.cardUnavailable))
            return
          }
          continuation.resume(returning: operation(held.operations, context))
        }
      }
      guard await DocumentRegistry.shared.accepts(choice) else {
        endForCardLeft()
        return .connected(.completionAmbiguous)
      }
      settle(outcome: outcome)
      return .connected(outcome)
    }

    private func appBackgrounded() async {
      await chain.run {
        await self.endForBackground()
      }
    }

    private func endByOwner() {
      end(hold.end(.closedByOwner))
    }

    private func expireIfIdle() {
      expirationTask?.cancel()
      expirationTask = nil
      // A session idle past its limit ends here, whether or not the idle
      // task got to run, so the request opens a fresh one.
      let idleVerdict = hold.tick(nowMs: Self.nowMs())
      if case .end = idleVerdict {
        end(idleVerdict)
      }
    }

    private func releaseOtherReader(_ choice: DocumentRegistry.SoleReader) {
      if let heldChannel, heldChannel.choice != choice { endForCardLeft() }
    }

    private func releaseDisplacedChannel() async {
      guard let heldChannel, !(await DocumentRegistry.shared.accepts(heldChannel.choice)) else {
        return
      }
      endForCardLeft()
    }

    private func endForCardLeft() {
      end(hold.end(.cardLeft))
    }

    private func endForBackground() {
      end(hold.end(.appBackgrounded))
    }

    private func adopt(_ held: HeldChannel) {
      heldChannel = held
      hold.sessionOpened(nowMs: Self.nowMs())
      hold.channelPrepared()
      credentials.mutate { $0.sessionEnded() }
    }

    /// Releases the session whatever the hold said, recording an ending.
    private func end(_ verdict: CardSessionHold.Verdict) {
      if case .end = verdict {
        OperationPhaseTrace.mark("session-ended")
      }
      heldChannel?.session.end()
      heldChannel = nil
      expirationTask?.cancel()
      expirationTask = nil
      credentials.mutate { $0.sessionEnded() }
    }

    private func settle(outcome: RappCardExecutor.Outcome) {
      let verdict = hold.operationFinished(
        answered: outcome.cardAnswered,
        nowMs: Self.nowMs()
      )
      guard case .keep = verdict else {
        end(verdict)
        return
      }
      armIdleLimit()
    }

    private func armIdleLimit() {
      expirationTask?.cancel()
      expirationTask = Task { [weak self] in
        try? await Task.sleep(for: .seconds(CardSessionHold.readerIdleLimitSeconds))
        guard !Task.isCancelled else { return }
        await self?.idleExpired()
      }
    }

    private func idleExpired() {
      let verdict = hold.tick(nowMs: Self.nowMs())
      guard case .end = verdict else { return }
      end(verdict)
    }
  }
#endif

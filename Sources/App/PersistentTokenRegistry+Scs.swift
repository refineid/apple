// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && os(iOS) && targetEnvironment(simulator) && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import os
  import RappEngine
  import UIKit

  extension PersistentTokenRegistry {
    /// A simulator browser test borrows one confirmed offer before switching
    /// to Safari.
    ///
    /// It cannot dial, select a replacement or fall back locally.
    internal struct ScsReader: Sendable {
      internal let backend: ScsPairedSigningBackend
      fileprivate let route: ScsRoute

      internal func withCancellation(
        _ token: ScsPromptCancellationToken, _ action: () -> Data
      ) -> Data {
        _ = token.installAbort { route.stop() }
        defer { token.clearAbort() }
        return action()
      }

      internal func stop() {
        route.stop()
      }
    }

    private struct ScsState: Sendable {
      var ended = false
      var abort: (@Sendable () -> Void)?
      var qualified: CertBundle?
      var agreement = false
    }

    /// The SCS dispatcher runs synchronously on its serial background queue.
    ///
    /// All selection decisions and starts return to the registry's main actor.
    fileprivate final class ScsRoute: Sendable {
      private static let unavailable = ScsBackendFailure.signingUnavailable("phone unavailable")
      private static let millisecondsPerSecond: UInt64 = 1_000

      private let state = OSAllocatedUnfairLock(initialState: ScsState())
      private let session: RappHeldRequesterSession
      private let selection: RemoteDocumentReader.Selection
      private let signing: RemoteDocumentReader.Selection?
      private let generation: UInt64
      private let lease: UUID
      @MainActor private var lockObserver: (any NSObjectProtocol)?

      @MainActor
      fileprivate init(
        session: RappHeldRequesterSession,
        selection: RemoteDocumentReader.Selection,
        signing: RemoteDocumentReader.Selection?,
        generation: UInt64,
        lease: UUID
      ) {
        self.session = session
        self.selection = selection
        self.signing = signing
        self.generation = generation
        self.lease = lease
        lockObserver = NotificationCenter.default.addObserver(
          forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
          object: nil, queue: nil
        ) { [weak self] _ in self?.stop() }
      }

      @MainActor
      private func selected(qualified: Bool) -> Bool {
        let owner = PersistentTokenRegistry.shared
        guard !state.withLock({ $0.ended }), UIApplication.shared.isProtectedDataAvailable,
          owner.holderSession === session, owner.phoneSelectionGeneration == generation,
          DocumentRegistry.shared.remoteSelection == selection
        else { return false }
        guard qualified else { return true }
        guard let signing else { return false }
        return DocumentRegistry.shared.remoteSelection(for: .readSignatureCertificate) == signing
      }

      fileprivate func current() -> Bool {
        let qualified = state.withLock { $0.qualified != nil }
        if Thread.isMainThread {
          return MainActor.assumeIsolated { selected(qualified: qualified) }
        }
        return DispatchQueue.main.sync {
          MainActor.assumeIsolated { selected(qualified: qualified) }
        }
      }

      /// The first qualified request alone may cause the deferred public read.
      fileprivate func qualifiedCertificate() -> Data? {
        guard let signing, current() else { return nil }
        if let leaf = state.withLock({ $0.qualified }) {
          return leaf.isCurrent(at: Date()) ? leaf.leafDER : nil
        }
        let seconds = ScsServerLimits.standard.signTimeoutSeconds
        let limit =
          RappPlatformClock().monotonicMilliseconds()
          + UInt64(seconds * Double(Self.millisecondsPerSecond))
        return try? wait(until: limit) { [self] in
          guard selected(qualified: true) else { throw Self.unavailable }
          let response = try await session.performBound(
            .readSignatureCertificate, for: signing.binding,
            until: Date().addingTimeInterval(seconds)
          ) { self.selected(qualified: true) }
          guard selected(qualified: true), case .signatureCertificate(let der) = response,
            der != selection.authentication.leafDER,
            let leaf = CertBundle(leafDER: der, issuerDER: nil, role: .qualifiedSignature),
            leaf.isCurrent(at: Date())
          else { throw Self.unavailable }
          state.withLock { held in
            if !held.ended { held.qualified = leaf }
          }
          return der
        }
      }

      fileprivate func exchange(
        _ operation: ScsRemoteSignature
      ) throws -> (RappOperationIdentifier, Data) {
        do {
          return try wait(until: operation.deadline) { [self] in
            let qualified = operation.binding.kind == .signature
            let target = qualified ? signing : selection
            guard let target, selected(qualified: qualified),
              let leaf = qualified ? state.withLock({ $0.qualified }) : selection.authentication,
              leaf.isCurrent(at: Date()),
              RappCertificateFingerprint(certificate: leaf.leafDER)
                == operation.binding.certificateFingerprint
            else { throw Self.unavailable }
            let answer = try await session.performScs(operation, for: target.binding) {
              self.selected(qualified: qualified)
            }
            guard selected(qualified: qualified), leaf.isCurrent(at: Date()) else {
              throw Self.unavailable
            }
            state.withLock { held in
              if case .begin = operation.binding.form {
                held.agreement = true
              } else {
                held.agreement = false
              }
            }
            return answer
          }
        } catch RappHeldRequesterSession.OperationError.terminal(.userCancelled),
          RappHeldRequesterSession.OperationError.terminal(.retryFloor)
        {
          throw ScsBackendFailure.credentialRefused("phone declined")
        } catch {
          throw Self.unavailable
        }
      }

      fileprivate func stop() {
        let retired = state.withLock { held -> ScsState? in
          guard !held.ended else { return nil }
          defer { held = ScsState(ended: true) }
          return held
        }
        guard let retired else { return }
        retired.abort?()
        if retired.abort != nil || retired.agreement { session.close() }
        Task { @MainActor in
          if let lockObserver { NotificationCenter.default.removeObserver(lockObserver) }
          lockObserver = nil
          let owner = PersistentTokenRegistry.shared
          owner.sessionSlot.endRequest(lease)
          if owner.holderSession === session { owner.yieldIdleSession() }
        }
      }

      private func wait<Answer: Sendable>(
        until deadline: UInt64, operation: @escaping @MainActor @Sendable () async throws -> Answer
      ) throws -> Answer {
        let now = RappPlatformClock().monotonicMilliseconds()
        guard !Thread.isMainThread, now < deadline else { throw Self.unavailable }
        let done = DispatchSemaphore(value: 0)
        let result = OSAllocatedUnfairLock<Result<Answer, any Error>?>(initialState: nil)
        let submitted = state.withLock { held in
          guard !held.ended, held.abort == nil else { return false }
          let task = Task { @MainActor in
            let outcome: Result<Answer, any Error>
            do {
              try Task.checkCancellation()
              outcome = .success(try await operation())
            } catch {
              outcome = .failure(error)
            }
            result.withLock { $0 = outcome }
            done.signal()
          }
          held.abort = {
            task.cancel()
            done.signal()
          }
          return true
        }
        guard submitted else { throw Self.unavailable }
        defer { state.withLock { $0.abort = nil } }
        let timeout = DispatchTime.now() + .milliseconds(Int(clamping: deadline - now))
        guard done.wait(timeout: timeout) == .success,
          RappPlatformClock().monotonicMilliseconds() < deadline,
          let response = result.withLock({ $0 }), current()
        else {
          stop()
          throw Self.unavailable
        }
        return try response.get()
      }
    }

    /// The caller owns teardown through the lifetime of the loopback server.
    internal func scsReader(origin: String) -> ScsReader? {
      guard UIDevice.current.userInterfaceIdiom == .pad,
        UIApplication.shared.isProtectedDataAvailable,
        let session = holderSession, let token = holderSessionToken,
        let selection = DocumentRegistry.shared.remoteSelection,
        let lease = sessionSlot.beginRequest()
      else { return nil }
      let route = ScsRoute(
        session: session, selection: selection,
        signing: DocumentRegistry.shared.remoteSelection(for: .readSignatureCertificate),
        generation: phoneSelectionGeneration, lease: lease)
      guard
        let backend = try? ScsPairedSigningBackend(
          origin: origin, authentication: selection.authentication.leafDER,
          qualified: { route.qualifiedCertificate() },
          binding: ScsDocumentBinding(selection: lease, source: token),
          isCurrent: { route.current() }, exchange: { try route.exchange($0) })
      else {
        route.stop()
        return nil
      }
      return ScsReader(backend: backend, route: route)
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RappEngine
import Testing

@testable import CardCore
@testable import RefineIDTestHost

/// The signing steps and the certificate read ahead of them.
@Suite
internal struct DocumentSigningPhaseTests {
  private enum Fixture {
    static let phases: [DocumentSigningPhase] = [.card, .phone, .timestamp, .validation]
    static let certificate = Data("certificate".utf8)
    static func binding() throws -> RappHeldRequesterSession.CardBinding {
      let leaf = try #require(RappCertificateFingerprint(certificate: certificate))
      return try #require(
        RappHeldRequesterSession.CardBinding.observing(.present(leaf), after: nil))
    }
  }

  private struct ReadFailure: Error {}

  /// What a test saw, from whichever task saw it.
  private final class Seen<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    var value: Value {
      lock.withLock { stored }
    }

    init(_ initial: Value) {
      stored = initial
    }

    func update(_ change: (inout Value) -> Void) {
      lock.withLock { change(&stored) }
    }
  }

  /// Every step reads as its own line.
  @Test
  internal func everyStepHasItsOwnNote() {
    let notes = Fixture.phases.map(\.note)
    #expect(notes.allSatisfy { !$0.isEmpty })
    #expect(Set(notes).count == notes.count)
  }

  /// Steps reach the observer of the signature that reports them.
  @Test
  internal func reportedStepsReachTheObserver() {
    let seen = Seen([DocumentSigningPhase]())
    let observer: @Sendable (DocumentSigningPhase) -> Void = { phase in
      seen.update { $0.append(phase) }
    }
    DocumentSigner.$phaseObserver.withValue(observer) {
      DocumentSigner.report(.phone)
      DocumentSigner.report(.timestamp)
    }
    DocumentSigner.report(.validation)
    #expect(seen.value == [.phone, .timestamp])
  }

  #if REFINEID_REMOTE_CARD
    /// The same certificate on the same phone after a retap is a fresh read.
    @Test
    internal func certificateIsReadOncePerCardPresence() async throws {
      let first = try Fixture.binding()
      let second = try Fixture.binding()
      let store = DocumentSigner.RemoteCertificateStore()
      let reads = Seen(0)
      let fetch: @Sendable () -> Data = {
        reads.update { $0 += 1 }
        return Fixture.certificate
      }
      _ = try await store.certificate(for: first, fetch: fetch)
      _ = try await store.certificate(for: first, fetch: fetch)
      #expect(reads.value == 1)
      _ = try await store.certificate(for: second, fetch: fetch)
      #expect(reads.value == 2)
      await store.forget(first)
      _ = try await store.certificate(for: second, fetch: fetch)
      #expect(reads.value == 2)
      await store.forget(second)
      _ = try await store.certificate(for: second, fetch: fetch)
      #expect(reads.value == 3)
    }

    @Test
    internal func certificateReadFailuresAreDistinctFromSigningFailures() async throws {
      let binding = try Fixture.binding()
      let store = DocumentSigner.RemoteCertificateStore()
      for reason in [RappTerminalReason.cardError, .operationFailed] {
        do {
          _ = try await store.certificate(for: binding) {
            throw RappRequesterClientError.terminal(reason)
          }
          Issue.record("The failed read returned a certificate")
        } catch DocumentSigner.Failure.remote(.certificateReadFailed) {
          continue
        }
      }
      await #expect(throws: RappRequesterClientError.terminal(.userCancelled)) {
        try await store.certificate(for: binding) {
          throw RappRequesterClientError.terminal(.userCancelled)
        }
      }
      let certificate = try await store.certificate(for: binding) { Fixture.certificate }
      #expect(certificate == Fixture.certificate)
    }

    /// A failed read is not held: the next signature reads again.
    @Test
    internal func failedReadIsRetried() async throws {
      let first = try Fixture.binding()
      let store = DocumentSigner.RemoteCertificateStore()
      await #expect(throws: ReadFailure.self) {
        try await store.certificate(for: first) { throw ReadFailure() }
      }
      let certificate = try await store.certificate(for: first) {
        Fixture.certificate
      }
      #expect(certificate == Fixture.certificate)
    }
  #endif
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RefineIDTestHost

/// When a card that stays without an identity starts to warn.
@Suite
@MainActor
internal struct SettleDeadlineTests {
  private enum Fixture {
    static let recovery: Duration = .milliseconds(40)
    static let limit: Duration = .milliseconds(100)
    static let poll: Duration = .milliseconds(10)
    static let patience = 100
  }

  private final class Changes {
    var values: [Bool] = []
  }

  private static func wait(until condition: () -> Bool) async throws {
    for _ in 0..<Fixture.patience where !condition() {
      try await Task.sleep(for: Fixture.poll)
    }
  }

  /// A card that stays without an identity warns after the limit.
  @Test
  internal func warnsAfterTheLimit() async throws {
    let changes = Changes()
    let deadline = SettleDeadline(limit: Fixture.limit) { changes.values.append($0) }
    deadline.cardWithoutIdentity(true)
    #expect(!deadline.hasExpired)
    try await Self.wait { deadline.hasExpired }
    #expect(changes.values == [true])
  }

  /// A card that gets its identity in time never warns.
  @Test
  internal func settlingInTimeNeverWarns() async throws {
    let changes = Changes()
    let deadline = SettleDeadline(limit: Fixture.limit) { changes.values.append($0) }
    deadline.cardWithoutIdentity(true)
    deadline.cardWithoutIdentity(false)
    try await Task.sleep(for: Fixture.limit * 2)
    #expect(!deadline.hasExpired)
    #expect(changes.values.isEmpty)
  }

  /// The warning clears as soon as the state ends.
  @Test
  internal func warningClearsWhenTheStateEnds() async throws {
    let changes = Changes()
    let deadline = SettleDeadline(limit: Fixture.limit) { changes.values.append($0) }
    deadline.cardWithoutIdentity(true)
    try await Self.wait { deadline.hasExpired }
    deadline.cardWithoutIdentity(false)
    #expect(!deadline.hasExpired)
    #expect(changes.values == [true, false])
  }

  /// Recovery runs once before the warning when a card stalls.
  @Test
  internal func recoversOnceBeforeWarning() async throws {
    let changes = Changes()
    var recoveries = 0
    var recoveriesAtWarning: Int?
    let deadline = SettleDeadline(
      limit: Fixture.limit,
      recoveryDelay: Fixture.recovery,
      onRecover: { recoveries += 1 },
      onChange: { expired in
        recoveriesAtWarning = recoveries
        changes.values.append(expired)
      }
    )
    deadline.cardWithoutIdentity(true)
    try await Self.wait { deadline.hasExpired }
    #expect(recoveriesAtWarning == 1)
    #expect(recoveries == 1)
    #expect(changes.values == [true])
  }

  /// Settling after recovery cancels the warning.
  @Test
  internal func settlingAfterRecoveryCancelsWarning() async throws {
    let changes = Changes()
    var recoveries = 0
    weak var deadlineToSettle: SettleDeadline?
    let deadline = SettleDeadline(
      limit: Fixture.limit,
      recoveryDelay: Fixture.recovery,
      onRecover: {
        recoveries += 1
        deadlineToSettle?.cardWithoutIdentity(false)
      },
      onChange: { changes.values.append($0) }
    )
    deadlineToSettle = deadline
    deadline.cardWithoutIdentity(true)
    try await Self.wait { recoveries == 1 }
    try await Task.sleep(for: Fixture.limit * 2)
    #expect(recoveries == 1)
    #expect(!deadline.hasExpired)
    #expect(changes.values.isEmpty)
  }

  /// Settling before the recovery delay skips recovery entirely.
  @Test
  internal func settlingEarlySkipsRecovery() async throws {
    let changes = Changes()
    var recoveries = 0
    let deadline = SettleDeadline(
      limit: Fixture.limit,
      recoveryDelay: Fixture.recovery,
      onRecover: { recoveries += 1 },
      onChange: { changes.values.append($0) }
    )
    deadline.cardWithoutIdentity(true)
    deadline.cardWithoutIdentity(false)
    try await Task.sleep(for: Fixture.limit * 2)
    #expect(recoveries == 0)
    #expect(!deadline.hasExpired)
    #expect(changes.values.isEmpty)
  }

  @Test
  internal func tokenArrivalCancelsInFlightRecovery() async {
    let started = AsyncStream.makeStream(of: Void.self)
    let finished = AsyncStream.makeStream(of: Bool.self)
    let changes = Changes()
    let deadline = SettleDeadline(
      limit: Fixture.limit,
      recoveryDelay: Fixture.recovery,
      onRecover: {
        started.continuation.finish()
        try? await Task.sleep(for: Fixture.limit * Fixture.patience)
        finished.continuation.yield(Task.isCancelled)
        finished.continuation.finish()
      },
      onChange: { changes.values.append($0) }
    )
    deadline.cardWithoutIdentity(true)
    var arrival = started.stream.makeAsyncIterator()
    _ = await arrival.next()
    deadline.cardWithoutIdentity(false)
    var result = finished.stream.makeAsyncIterator()
    let cancelled = await result.next()
    #expect(cancelled == true)
    #expect(!deadline.hasExpired)
    #expect(changes.values.last != true)
  }
}

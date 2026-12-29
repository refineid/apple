// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
internal struct HeldFieldTests {
  private typealias Fakes = WarmNearFieldFakes

  @Test
  internal func aQueuedHoldCannotOpenAReplacementField() async {
    let reader = Fakes.Reader(idleLifeMs: .max, fieldLifeMs: .max)
    let log = Fakes.EventLog()
    let core = WarmNearField<Fakes.Field>(
      open: { _ in reader.open() }, clock: { reader.clock.read() }, pace: nil,
      report: { log.record($0) })
    let opening = NearFieldOpening.cardAccessNumber("access number")
    let first = await core.execute(opening: opening, operation: .authentication) { _, _ in
      Fakes.Outcome.signed
    }
    #expect(first == .signed)
    await core.close(.cardLeft)
    let result = await core.execute(
      opening: opening, operation: .authentication, requiresExistingField: true
    ) { _, _ in Fakes.Outcome.signed }
    #expect(result == nil)
    #expect(reader.opens == 1)
  }
}

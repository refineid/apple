// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Testing

@testable import RefineIDTestHost

internal struct NearFieldArrivalTests {
  @Test
  internal func reportsAPresentCardOnce() async {
    let arrival = NearFieldArrival()
    var checks = 0
    arrival.signal()
    let state = await arrival.wait {
      checks += 1
      return .detected
    }
    #expect(state == .detected)
    #expect(checks == 1)
  }

  @Test
  internal func repeatedEventsWakeTheSameWaiter() async {
    let fallback = Duration.seconds(5)
    let arrival = NearFieldArrival(pollInterval: fallback)
    let start = ContinuousClock.now
    var checks = 0
    let state = await arrival.wait {
      checks += 1
      if checks == 1 {
        arrival.signal()
        arrival.signal()
        return .waiting
      }
      return .detected
    }
    #expect(state == .detected)
    #expect(checks == 2)
    #expect(start.duration(to: .now) < fallback)
  }

  @Test
  internal func pollingCoversAMissedDismissal() async {
    var waiting = true
    let state = await NearFieldArrival().wait {
      defer { waiting = false }
      return waiting ? .waiting : .dismissed
    }
    #expect(state == .dismissed)
  }

  @Test
  internal func cancelledWaitDoesNotClaimDetection() async {
    let result = await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await NearFieldArrival().wait { .detected }
    }.value
    #expect(result == .dismissed)
  }
}

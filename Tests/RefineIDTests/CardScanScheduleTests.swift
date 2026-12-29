// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Testing

@testable import RefineIDTestHost

@Suite
internal struct CardScanScheduleTests {
  private static let expectedSpacingMilliseconds = 150
  private static let spacing = Duration.milliseconds(expectedSpacingMilliseconds)

  @Test
  internal func firstFrameStartsImmediatelyAndSkippedFramesDoNotMoveTheDeadline() {
    var schedule = CardScanSchedule()
    let first = ContinuousClock.now
    let deadline = first.advanced(by: Self.spacing)
    let firstFrame = schedule.begin(at: first)
    #expect(firstFrame)
    let sameInstant = schedule.begin(at: first)
    #expect(!sameInstant)
    let justBeforeDeadline = schedule.begin(at: deadline.advanced(by: .nanoseconds(-1)))
    #expect(!justBeforeDeadline)
    let atDeadline = schedule.begin(at: deadline)
    #expect(atDeadline)
  }

  @Test
  internal func slowRecognitionDoesNotCauseASecondDelayOrACatchUpBurst() {
    var schedule = CardScanSchedule()
    let first = ContinuousClock.now
    let afterSlowPass = first.advanced(by: .seconds(1))
    let firstFrame = schedule.begin(at: first)
    #expect(firstFrame)
    let afterDelay = schedule.begin(at: afterSlowPass)
    #expect(afterDelay)
    let adjacentFrame = schedule.begin(at: afterSlowPass.advanced(by: .nanoseconds(1)))
    #expect(!adjacentFrame)
    let nextAttempt = schedule.begin(at: afterSlowPass.advanced(by: Self.spacing))
    #expect(nextAttempt)
  }

  @Test
  internal func aCompletedScanStaysClosedAndANewRecognizerStartsFresh() {
    var schedule = CardScanSchedule()
    let first = ContinuousClock.now
    let firstFrame = schedule.begin(at: first)
    #expect(firstFrame)
    schedule.finish()
    let afterCompletion = schedule.begin(at: first.advanced(by: .seconds(1)))
    #expect(!afterCompletion)
    var next = CardScanSchedule()
    let freshScan = next.begin(at: first)
    #expect(freshScan)
  }
}

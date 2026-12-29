// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Dispatch
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct CardScanLifecycleTests {
  @Test
  internal func dismissalWhilePermissionIsPendingNeverConfiguresTheCamera() throws {
    let scanner = CardScanLifecycle()
    let request = try #require(scanner.appear())
    #expect(!scanner.dismiss())
    #expect(!request.isActive)
    #expect(!scanner.isRequesting(request))
    #expect(scanner.capture == nil)
    let started = scanner.beginCapture(for: request, authorized: true) {
      Issue.record("A dismissed prompt must not touch the camera")
      return true
    }
    #expect(!started)
    #expect(scanner.appear() == nil)
  }

  @Test
  internal func anEarlierPermissionCannotAuthorizeANewAppearance() throws {
    let scanner = CardScanLifecycle()
    let first = try #require(scanner.appear())
    #expect(scanner.appear() == nil)
    #expect(!scanner.disappear())
    let second = try #require(scanner.appear())
    let stale = scanner.beginCapture(for: first, authorized: true) {
      Issue.record("Only the new appearance can configure capture")
      return true
    }
    #expect(!stale)
    #expect(scanner.isRequesting(second))
    #expect(scanner.beginCapture(for: second, authorized: true) { true })
    #expect(scanner.capture === second)
  }

  @Test
  internal func interruptedScanRestartsAndRejectsLateFrames() throws {
    let scanner = CardScanLifecycle()
    let first = try #require(scanner.appear())
    #expect(scanner.beginCapture(for: first, authorized: true) { true })
    #expect(scanner.appear() == nil)
    #expect(scanner.disappear())
    #expect(!first.isActive)
    #expect(scanner.capture == nil)
    #expect(!scanner.disappear())
    let second = try #require(scanner.appear())
    #expect(scanner.beginCapture(for: second, authorized: true) { true })
    #expect(!scanner.acceptResult(from: first))
    #expect(second.isActive)
    #expect(scanner.acceptResult(from: second))
    #expect(!second.isActive)
    #expect(scanner.capture == nil)
    #expect(!scanner.acceptResult(from: second))
    #expect(!scanner.disappear())
    #expect(scanner.appear() == nil)
  }

  @Test
  internal func queuedCommandsRunOnlyForTheCurrentAppearance() async throws {
    let scanner = CardScanLifecycle()
    let first = try #require(scanner.appear())
    #expect(scanner.beginCapture(for: first, authorized: true) { true })

    let queue = DispatchQueue(label: "fi.refineid.tests.card-scan")
    let (executed, recorder) = AsyncStream<CardScanLifecycle.Appearance>.makeStream()
    let second: CardScanLifecycle.Appearance
    do {
      queue.suspend()
      defer { queue.resume() }
      first.enqueue(on: queue) { recorder.yield(first) }
      #expect(scanner.disappear())

      second = try #require(scanner.appear())
      #expect(scanner.beginCapture(for: second, authorized: true) { true })
      second.enqueue(on: queue) { recorder.yield(second) }
      queue.async { recorder.finish() }
    }

    var commands: [CardScanLifecycle.Appearance] = []
    for await command in executed { commands.append(command) }
    #expect(commands.count == 1)
    #expect(commands.first === second)
  }

  @Test
  internal func dismantlingStopsAnActiveScanOnlyOnce() throws {
    let scanner = CardScanLifecycle()
    let request = try #require(scanner.appear())
    #expect(scanner.beginCapture(for: request, authorized: true) { true })
    #expect(scanner.dismiss())
    #expect(!request.isActive)
    #expect(!scanner.acceptResult(from: request))
    #expect(!scanner.dismiss())
    #expect(!scanner.disappear())
    #expect(scanner.appear() == nil)
  }

  @Test
  internal func deniedPermissionAndFailedConfigurationCannotDeliverResults() throws {
    let scanner = CardScanLifecycle()
    let denied = try #require(scanner.appear())
    let started = scanner.beginCapture(for: denied, authorized: false) {
      Issue.record("A denied request must not touch the camera")
      return true
    }
    #expect(!started)
    #expect(!denied.isActive)
    #expect(!scanner.acceptResult(from: denied))
    #expect(!scanner.disappear())
    let unavailable = try #require(scanner.appear())
    #expect(!scanner.beginCapture(for: unavailable, authorized: true) { false })
    #expect(!unavailable.isActive)
    #expect(!scanner.acceptResult(from: unavailable))
    #expect(!scanner.disappear())
    #expect(scanner.appear() != nil)
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation
import HardwareHarnessLib

/// Live CryptoTokenKit + PC/SC reset implementation of ``HarnessSessionOpener``.
internal struct LiveSlotOpener: HarnessSessionOpener, @unchecked Sendable {
  fileprivate final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    fileprivate init(_ value: Value) {
      self.storage = value
    }

    fileprivate func get() -> Value {
      lock.lock()
      defer { lock.unlock() }
      return storage
    }

    fileprivate func set(_ value: Value) {
      lock.lock()
      storage = value
      lock.unlock()
    }
  }

  private static let sessionWaitSeconds = 10
  private static let responseWaitSeconds = 15
  private static let postResetPauseSeconds = 0.15

  private static let policy = SmartCardChannel.WaitPolicy(
    sessionWait: .seconds(sessionWaitSeconds),
    responseWait: .seconds(responseWaitSeconds),
    signatureRoute: .structured
  )

  internal let slotName: String
  internal let answerToReset: Data?

  internal static func collectObservations() async throws -> [ReaderSlotObservation] {
    guard let manager = TKSmartCardSlotManager.default else {
      throw HarnessError.missingSmartcardEntitlement
    }
    var observations: [ReaderSlotObservation] = []
    for name in manager.slotNames {
      if let slot = await manager.getSlot(withName: name) {
        observations.append(ReaderSlotObservation(name: name, slot: slot))
      }
    }
    return observations
  }

  internal static func select(
    interface: HarnessInterface,
    slotFilter: String?
  ) async throws -> Self {
    let observations = try await collectObservations()
    let selected = try HarnessReaderInventory.selectSlot(
      from: observations,
      interface: interface,
      slotFilter: slotFilter
    )
    return Self(slotName: selected.name, answerToReset: selected.answerToReset)
  }

  internal func withSession<Value>(
    resetOnExit: Bool,
    _ body: (any CardChannel) throws -> Value
  ) throws -> Value {
    let card = try makeCard()
    let channel = SmartCardChannel(card, policy: Self.policy)
    defer {
      if resetOnExit {
        _ = SlotCardReset.resetCard(slotNamed: slotName)
        Thread.sleep(forTimeInterval: Self.postResetPauseSeconds)
      }
    }
    return try channel.withSession { openChannel in
      try body(openChannel)
    }
  }

  internal func withForcedT0Session<Value>(
    _ body: (any CardChannel) throws -> Value
  ) throws -> Value {
    let card = try makeCard()
    card.allowedProtocols = .t0
    let semaphore = DispatchSemaphore(value: 0)
    let opened = LockedBox(false)
    let failure = LockedBox<String?>(nil)
    card.beginSession { success, error in
      opened.set(success)
      if let error {
        failure.set(String(describing: error))
      }
      semaphore.signal()
    }
    let waitResult = semaphore.wait(timeout: .now() + .seconds(Self.sessionWaitSeconds))
    guard waitResult == .success, opened.get() else {
      throw HarnessError.sessionFailed(failure.get() ?? "T=0 beginSession timed out")
    }
    defer { card.endSession() }
    let channel = SmartCardChannel(card, policy: Self.policy)
    return try body(channel)
  }

  private func makeCard() throws -> TKSmartCard {
    guard
      let manager = TKSmartCardSlotManager.default,
      let slot = manager.slotNamed(slotName),
      let card = slot.makeSmartCard()
    else {
      throw HarnessError.sessionFailed("slot '\(slotName)' unavailable")
    }
    return card
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

extension CardManagementModel {
  /// Resets PIN 1 and then PIN 2 with one PUK entry.
  ///
  /// Each reset is its own card operation with its own PUK floor check.
  /// PIN 2 is sent only after PIN 1 was reset, and the counters are
  /// applied once both have answered, so the form stays on screen while
  /// the card works.
  internal func unblockBoth(puk: String, newPin1: String, newPin2: String) async -> Bool {
    guard beginCardOperation(.managePins) else { return false }
    return await CardMaintenance.$organizationSerial.withValue(organizationSerial) {
      await resetPair(puk: puk, newPin1: newPin1, newPin2: newPin2)
    }
  }

  private func resetPair(puk: String, newPin1: String, newPin2: String) async -> Bool {
    let originalTransport = transport
    let number = offeredCardAccessNumber
    working = true
    failure = nil
    notice = nil
    let first = await CardMaintenance.unblockPin1(
      puk: puk,
      new: newPin1,
      transport: transport,
      cardAccessNumber: offeredCardAccessNumber
    )
    guard CardRequest.acceptsMutation(first.snapshot) else {
      working = false
      return false
    }
    guard first.outcome == .success else {
      working = false
      failure = message(for: first.outcome, presenting: .puk, spending: .puk)
      await finishMutation(first.snapshot)
      return false
    }
    guard originalTransport == transport, number == offeredCardAccessNumber, canContactCard else {
      working = false
      failure = unreadableCardMessage
      await finishMutation(first.snapshot)
      return false
    }
    let second = await CardMaintenance.unblockPin2(
      puk: puk,
      new: newPin2,
      transport: transport,
      cardAccessNumber: offeredCardAccessNumber
    )
    working = false
    guard CardRequest.acceptsMutation(second.snapshot) else { return false }
    if second.outcome == .success {
      notice = String(localized: "Basic PIN 1 and Signature PIN 2 reset.")
    } else {
      failure = message(for: second.outcome, presenting: .puk, spending: .puk)
        .map { String(localized: "Basic PIN 1 was reset, but Signature PIN 2 was not: \($0)") }
    }
    #if os(macOS)
      let latest = second.snapshot
    #else
      let latest = second.snapshot ?? first.snapshot
    #endif
    await finishMutation(latest)
    return second.outcome == .success
  }
}

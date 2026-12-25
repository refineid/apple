// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension CardManagementModel {
  internal func changePin1(current: String, new: String) async -> Bool {
    await perform(
      presenting: .pin1, spending: .pin1, accepted: String(localized: "Basic PIN 1 changed.")
    ) {
      await CardMaintenance.changePin1(
        current: current,
        new: new,
        transport: transport,
        cardAccessNumber: offeredCardAccessNumber
      )
    }
  }

  internal func changePin2(current: String, new: String) async -> Bool {
    await perform(
      presenting: .pin2, spending: .pin2, accepted: String(localized: "Signature PIN 2 changed.")
    ) {
      await CardMaintenance.changePin2(
        current: current,
        new: new,
        transport: transport,
        cardAccessNumber: offeredCardAccessNumber
      )
    }
  }

  internal func unblock(target: CredentialRole, puk: String, new: String) async -> Bool {
    let accepted =
      target == .pin2
      ? String(localized: "Signature PIN 2 reset.")
      : String(localized: "Basic PIN 1 reset.")
    return await perform(presenting: .puk, spending: .puk, accepted: accepted) {
      if target == .pin2 {
        return await CardMaintenance.unblockPin2(
          puk: puk,
          new: new,
          transport: transport,
          cardAccessNumber: offeredCardAccessNumber
        )
      }
      return await CardMaintenance.unblockPin1(
        puk: puk,
        new: new,
        transport: transport,
        cardAccessNumber: offeredCardAccessNumber
      )
    }
  }
}

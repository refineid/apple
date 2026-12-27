// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

extension StatusWord {
  internal var fixtureBytes: Data {
    Data([
      UInt8(encoded >> Iso7816Values.byteShift),
      UInt8(encoded & Iso7816Values.lowByteMask),
    ])
  }
}

/// Public, read-only replies from the virtual card. A status query
/// represents the remaining attempts without presenting any credential.
extension ResponseApdu {
  internal static let selectedFile = status(.success)

  internal var fixtureBytes: Data { payload + statusWord.fixtureBytes }

  internal static func status(_ word: StatusWord) -> Self {
    Self(payload: Data(), statusWord: word)
  }

  internal static func pinStatus(_ pin: VirtualIDCard.CredentialState) throws -> Self {
    let count = try #require(RetryCount(attemptsRemaining: pin.attemptsRemaining))
    return status(count.isBlocked ? .authenticationBlocked : .pinIncorrect(remaining: count))
  }

  internal static func pinChangeRecord(_ pin: VirtualIDCard.CredentialState) -> Self {
    let flag = EstonianEidTestFixture.pinChangedFlagResponse(changed: !pin.isFactoryValue)
    return Self(payload: flag, statusWord: .success)
  }

  internal static func pukAttributes(_ remaining: RetryCount) -> Self {
    let attributes = Data([
      FineidValues.pinAttributesTagHigh,
      FineidValues.pinAttributesTagLow,
      FineidValues.pinAttributesLength,
      remaining.attemptsRemaining,
      FineidValues.usageUnlimited,
      FineidValues.unblockingUnlimited,
      FineidValues.usageUnlimited,
    ])
    return Self(payload: attributes, statusWord: .success)
  }
}

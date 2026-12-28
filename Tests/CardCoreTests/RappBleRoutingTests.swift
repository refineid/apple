// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RappEngine

/// Verifies pairing routing on the RAPP GATT transport.
@Suite
internal struct RappBleRoutingTests {
  @Test
  internal func testBlePairingPreambleNamesThePairingPurpose() throws {
    let preamble = try rappPairingPreamble(transportProfile: RappBleGattProfile.name)
    #expect((RappBleRoutingPurpose(preamble: preamble)) == (.pairing))
    #expect((RappBleRoutingPurpose(preamble: Data("noise".utf8))) == nil)
  }
}

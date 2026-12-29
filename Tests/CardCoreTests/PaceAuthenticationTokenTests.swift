// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Compare the complete token input with independent published bytes instead
/// of asking the synthetic card to repeat the implementation's encoding.
@Suite
internal struct PaceAuthenticationTokenTests {
  /// The brainpoolP384r1 base point, RFC 5639 section 3.6.
  private static let generatorX =
    "1D1C64F068CF45FFA2A63A81B7C13F6B8847A3E77EF14FE3DB7FCAFE0CBD10"
    + "E8E826E03436D646AAEF87B2E247D4AF1E"
  private static let generatorY =
    "8ABE1D7520F9C2A45CB1EB8E95CFD55262B70B29FEEC5864E19C054FF99129"
    + "280E4646217791811142820341263C5315"

  /// Public-key template, mechanism identifier and uncompressed point
  /// (ICAO Doc 9303 Part 11 section 9.4.4, SEC 1 section 2.3.3).
  private static func reference(_ mechanism: String) -> Data {
    let templateAndOidHeader = "7F496F060A"
    let pointHeader = "866104"
    return WireHex.data(templateAndOidHeader + mechanism + pointHeader + generatorX + generatorY)
  }

  /// Complete MSE:Set AT for a CAN (BSI TR-03110-3 section B.14.1,
  /// table 4 and ICAO Doc 9303 Part 11 sections 9.2.3 and 9.5.1).
  @Test("The command sent to a card preserves the advertised domain")
  internal func securityEnvironment() throws {
    let references: [(PaceDomain, String)] = [
      (.nistP256, "0022C1A412800A04007F0007020204020483010284010C"),
      (.nistP384, "0022C1A412800A04007F0007020204020483010284010F"),
      (.brainpoolP384r1, "0022C1A412800A04007F00070202040204830102840110"),
    ]
    #expect(references.count == PaceDomain.allCases.count)
    for (domain, reference) in references {
      let command = try #require(
        PaceCommand.securityEnvironment(
          suite: PaceInfo(mapping: .generic, domain: domain),
          passwordReference: PaceValues.passwordReferenceCan))
      #expect(command == WireHex.data(reference))
    }
  }

  @Test("The generic mapping token binds its mechanism and the complete point")
  internal func genericToken() throws {
    let token = try PaceDataObject.authenticationTokenInput(
      for: BrainpoolP384r1.generator,
      suite: PaceInfo(mapping: .generic, domain: .brainpoolP384r1))
    #expect(token == Self.reference(CardAccessFixture.genericMappingOidHex))
  }

  @Test("The integrated mapping token names the advertised mechanism")
  internal func integratedToken() throws {
    let token = try PaceDataObject.authenticationTokenInput(
      for: BrainpoolP384r1.generator,
      suite: PaceInfo(mapping: .integrated, domain: .brainpoolP384r1))
    #expect(token == Self.reference(CardAccessFixture.integratedMappingOidHex))
  }
}

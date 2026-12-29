// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Synthetic EF.CardAccess records for the diagnostic and handshake paths.
///
/// The fixture supplies the FINEID identifiers independently of the parser.
internal struct CardAccessFileTests {
  private typealias Fixture = CardAccessFixture

  private static var supported: Data {
    Fixture.paceInfo(Fixture.genericMappingOidHex, parameter: Fixture.brainpoolP384)
  }

  /// Replace only the fields after the protocol, preserving malformed
  /// INTEGER encodings that a DER writer would canonicalize.
  private static func withFields(_ fields: String) -> Data {
    let protocolField = DerEncoder.tlv(
      Fixture.objectIdentifierTag, WireHex.data(Fixture.genericMappingOidHex))
    return DerEncoder.sequence([protocolField, WireHex.data(fields)])
  }

  @Test("The citizen card names its suite and advertises a different mapping too")
  internal func citizen() throws {
    let file = CardAccessFile(der: Fixture.citizenCard)
    let generic = try #require(file.entries.first)
    #expect(generic.isPace)
    #expect(!generic.usesIntegratedMapping)
    #expect(generic.protocolName == "PACE-ECDH-GM-AES-CBC-CMAC-256")
    #expect(generic.objectIdentifier == "0.4.0.127.0.7.2.2.4.2.4")
    #expect(generic.version == Int(Fixture.version))
    #expect(generic.parameterID == Int(Fixture.brainpoolP384))
    #expect(generic.parameterName == "brainpoolP384r1")
    let advertised = try #require(file.entries.last)
    #expect(advertised.protocolName == "PACE-ECDH-CAM-AES-CBC-CMAC-256")
    #expect(advertised.suite == nil)
    let selected = try #require(try CardAccess(file: file).genericMappingSuite)
    #expect(selected == generic.suite)
    #expect(selected.summary == "PACE-ECDH-GM-AES-CBC-CMAC-256 (brainpoolP384r1)")
  }

  @Test("The organization card reports integrated mapping and selects generic NIST P-384")
  internal func organization() throws {
    let file = CardAccessFile(der: Fixture.organizationCard)
    let integrated = try #require(file.entries.last)
    #expect(integrated.usesIntegratedMapping)
    #expect(integrated.protocolName == "PACE-ECDH-IM-AES-CBC-CMAC-256")
    #expect(integrated.parameterName == "NIST P-384 (secp384r1)")
    let selected = try #require(try CardAccess(file: file).genericMappingSuite)
    #expect(selected.mapping == .generic)
    #expect(selected.domain == .nistP384)
    #expect(selected.summary == "PACE-ECDH-GM-AES-CBC-CMAC-256 (NIST P-384 (secp384r1))")
  }

  @Test("Presentation order cannot change domain preference")
  internal func unorderedEntries() throws {
    let nist = Fixture.paceInfo(Fixture.genericMappingOidHex, parameter: Fixture.nistP384)
    let descending = Fixture.file([Self.supported, nist])
    let ascending = Fixture.file([nist, Self.supported])
    #expect(descending != ascending)
    let access = try CardAccess.parse(descending)
    #expect(access.suites.first?.domain == .brainpoolP384r1)
    #expect(access.genericMappingSuite?.domain == .nistP384)
    #expect(try CardAccess.parse(ascending).genericMappingSuite == access.genericMappingSuite)
  }

  @Test("Only supported domain identifiers can start a session")
  internal func registeredParameters() throws {
    for parameter in StandardizedDomainParameter.allCases {
      let entry = Fixture.paceInfo(Fixture.genericMappingOidHex, parameter: parameter.rawValue)
      let file = CardAccessFile(der: Fixture.file([entry]))
      let info = try #require(file.entries.first)
      #expect(info.parameterName == parameter.name)
      switch parameter.rawValue {
      case Fixture.brainpoolP384:
        #expect(info.parameterName == "brainpoolP384r1")
      case Fixture.nistP384:
        #expect(info.parameterName == "NIST P-384 (secp384r1)")
      case Fixture.nistP256:
        #expect(info.parameterName == "NIST P-256 (secp256r1)")
      default:
        break
      }
      let access = try CardAccess(file: file)
      let runnable = [Fixture.nistP256, Fixture.nistP384, Fixture.brainpoolP384]
      #expect((access.genericMappingSuite != nil) == runnable.contains(parameter.rawValue))
    }
  }

  @Test("An absent parameter remains absent and a required sign pad is consumed")
  internal func absentAndUnknownParameters() throws {
    let missing = Fixture.paceInfo(Fixture.genericMappingOidHex, parameter: nil)
    // INTEGER 128 requires a positive sign octet (X.690 section 8.3).
    let positiveWithSign = Self.withFields("02010202020080")
    let file = CardAccessFile(der: Fixture.file([missing, positiveWithSign]))
    let first = try #require(file.entries.first)
    #expect(first.version == Int(Fixture.version))
    #expect(first.parameterID == nil)
    let second = try #require(file.entries.last)
    let firstWithSignPad = Int(Int8.max) + 1
    #expect(second.parameterID == firstWithSignPad)
    #expect(second.parameterName == nil)
    #expect(try CardAccess(file: file).suites.isEmpty)
  }

  @Test("Other protocols never donate their integers to PACE")
  internal func otherProtocols() throws {
    // Chip Authentication, the X.690 section 8.19.5 example, an unregistered
    // CAM/cipher combination and an extra descendant of a PACE mechanism.
    let others = [
      ("04007F00070202030202", "0.4.0.127.0.7.2.2.3.2.2"),
      ("883703", "2.999.3"),
      ("04007F00070202040601", "0.4.0.127.0.7.2.2.4.6.1"),
      (Fixture.genericMappingOidHex + "01", "0.4.0.127.0.7.2.2.4.2.4.1"),
    ]
    for (hex, dotted) in others {
      let other = Fixture.paceInfo(hex, parameter: Fixture.nistP384)
      let file = CardAccessFile(der: Fixture.file([other, Self.supported]))
      let info = try #require(file.entries.first)
      #expect(!info.isPace)
      #expect(info.objectIdentifier == dotted)
      #expect(info.summary == dotted)
      #expect(info.version == nil)
      #expect(info.parameterID == nil)
      #expect(info.parameterName == nil)
      #expect(try CardAccess(file: file).genericMappingSuite?.domain == .brainpoolP384r1)
    }
  }

  @Test("An unsupported value cannot be truncated to a supported parameter")
  internal func outOfRangeParameters() throws {
    // Negative, a multi-byte number ending in a supported ID, and a
    // canonical integer too large for this implementation.
    let parameters = ["0201FF", "0202010F", "020901000000000000000F"]
    for field in parameters {
      let unsupported = Self.withFields("020102" + field)
      let file = CardAccessFile(der: Fixture.file([unsupported, Self.supported]))
      let access = try CardAccess(file: file)
      #expect(access.suites.count == 1)
      #expect(access.genericMappingSuite?.domain == .brainpoolP384r1)
    }
  }

  @Test("Malformed protocols cannot authorize a session through a later good record")
  internal func invalidProtocol() throws {
    // Missing OID, misplaced OID, empty OID, leading zero group, truncated group.
    let invalid = ["3003020105", "300602010206012A", "30020600", "30040602802A", "3003060181"]
    for raw in invalid {
      let file = CardAccessFile(der: Fixture.file([WireHex.data(raw), Self.supported]))
      #expect(file.entries.count == 1)
      #expect(file.entries.first?.parameterName == "brainpoolP384r1")
      #expect(throws: CardAccess.Failure.malformedSecurityInfo) {
        try CardAccess(file: file)
      }
    }
  }

  @Test("Malformed PACE fields fail the handshake while diagnostics retain good entries")
  internal func invalidPaceInfo() {
    // Empty INTEGER, redundant sign padding, wrong tag and trailing fields.
    let invalid = [
      "0200", "02020002", "0201020200", "02010202020010", "0201020202FFFF",
      "020102040110", "02010202011002010F", "0201FF0200",
    ]
    for raw in invalid {
      let file = CardAccessFile(der: Fixture.file([Self.supported, Self.withFields(raw)]))
      #expect(file.entries.count == 1)
      #expect(throws: CardAccess.Failure.malformedPaceInfo) {
        try CardAccess(file: file)
      }
    }
  }

  @Test("Unknown wide arcs do not invalidate the next supported entry")
  internal func wideArcs() throws {
    // X.690 section 8.19. The final arc of 2.25.18446744073709551616
    // exceeds UInt64 but is well formed in an unrelated protocol.
    let wide = "6982808080808080808000"
    let entry = Fixture.paceInfo(wide, parameter: nil)
    let file = CardAccessFile(der: Fixture.file([entry, Self.supported]))
    #expect(file.entries.count == 1)
    #expect(try CardAccess(file: file).genericMappingSuite?.domain == .brainpoolP384r1)
    for invalid in [wide + "80", wide + "8000", String(wide.dropLast("00".count))] {
      let malformed = Fixture.paceInfo(invalid, parameter: nil)
      #expect(throws: CardAccess.Failure.malformedSecurityInfo) {
        try CardAccess.parse(Fixture.file([malformed, Self.supported]))
      }
    }
  }

  @Test("DER rejects nonminimal lengths in each EF.CardAccess layer")
  internal func nonminimalLengths() {
    // A SET with one generic-mapping entry and standardized parameter 16.
    let oid = Fixture.genericMappingOidHex
    let fields = "060A" + oid + "020102020110"
    let valid = "31143012" + fields
    #expect((try? CardAccess.parse(WireHex.data(valid)).genericMappingSuite) != nil)
    for encoded in [
      "3181143012" + fields, "318200143012" + fields, "3115308112" + fields,
      "3115301306810A" + oid + "020102020110",
      "31153013060A" + oid + "02810102020110",
      "31153013060A" + oid + "02010202810110",
    ] {
      #expect(throws: CardAccess.Failure.self) { try CardAccess.parse(WireHex.data(encoded)) }
    }
  }

  @Test("Nonminimal framing blocks establishment but preserves independent diagnostic entries")
  internal func diagnosticAfterBadLength() {
    let first = WireHex.data("308112060A" + Fixture.genericMappingOidHex + "02010202010F")
    let file = CardAccessFile(der: Fixture.file([first, Self.supported]))
    #expect(file.entries.count == 1)
    #expect(file.entries.first?.parameterName == "brainpoolP384r1")
    #expect(throws: CardAccess.Failure.malformedSecurityInfo) { try CardAccess(file: file) }
  }

  @Test("The file contains exactly one SET")
  internal func invalidEnvelope() {
    for data in [Data(), WireHex.data("30020201"), Fixture.citizenCard + Fixture.citizenCard] {
      let file = CardAccessFile(der: data)
      #expect(file.entries.isEmpty)
      #expect(throws: CardAccess.Failure.notSecurityInfos) {
        try CardAccess(file: file)
      }
    }
  }

  @Test
  internal func anExplicitIntegratedSuiteIsRefusedBeforeAnyCommand() throws {
    let file = try CardAccess.parse(CardAccessFixture.integratedOnlyCard)
    let suite = try #require(file.suites.first)
    let mock = String(repeating: "0", count: CardAccessNumber.digitCount)
    let number = try #require(CardAccessNumber(digits: mock))
    let channel = TypedScriptedChannel(exchanges: [])
    #expect(throws: PaceEstablishment.Failure.noSupportedSuite) {
      try PaceEstablishment(channel: channel).establish(
        with: PacePassword(cardAccessNumber: number), suite: suite)
    }
    #expect(channel.isExhausted)
  }
}

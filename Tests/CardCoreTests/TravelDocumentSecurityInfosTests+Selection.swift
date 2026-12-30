// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

extension TravelDocumentSecurityInfosTests {
  private static func entries(_ records: [Data]) throws -> [TravelDocumentSecurityInfos.Entry] {
    let set = DerEncoder.setOf(records)
    return try TravelDocumentSecurityInfos.parse(
      dataGroup14: DerEncoder.tlv(TravelDocumentValues.dataGroup14Tag, set))
  }

  internal static func chipInfo(_ fields: Data) -> Data {
    DerEncoder.sequence([DerEncoder.tlv(DerValues.tagObjectIdentifier, idCaEcdhAes256Oid), fields])
  }

  private static func chipKey(_ identifier: Data = Data()) -> Data {
    DerEncoder.sequence([
      DerEncoder.tlv(DerValues.tagObjectIdentifier, idPkEcdhOid),
      sampleEcSpki, identifier,
    ])
  }

  @Test
  internal func selectionRequiresSupportedVersionAndExactProtocol() throws {
    let version = WireHex.data("020101")
    for fields in [Data(), WireHex.data("020100"), WireHex.data("020102"), WireHex.data("020103")] {
      let entries = try Self.entries([Self.chipInfo(fields), Self.chipKey()])
      #expect(TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries) == nil)
    }
    let parsed = try Self.entries([Self.chipKey()])
    let mismatched = TravelDocumentSecurityInfos.Entry.chipAuthenticationInfo(
      protocolLabel: "id-CA-ECDH-AES-CBC-CMAC-256", oid: Self.idCaEcdh3DesOid,
      version: 1, keyIdentifier: nil)
    #expect(
      TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: parsed + [mismatched]) == nil)
    let ambiguous = try Self.entries([Self.chipInfo(version), Self.chipKey(), Self.chipKey()])
    #expect(TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: ambiguous) == nil)
  }

  @Test
  internal func malformedIdentifiersCannotBecomeMissingIdentifiers() throws {
    let version = WireHex.data("020101")
    for hex in [
      "0200", "0201FF", "02020001", "02050100000000", "0500", "02", "0201010500",
    ] {
      let field = WireHex.data(hex)
      for entries in [
        try Self.entries([Self.chipInfo(version + field), Self.chipKey()]),
        try Self.entries([Self.chipInfo(version), Self.chipKey(field)]),
      ] {
        #expect(TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries) == nil)
      }
    }
    let maximum = WireHex.data("020500FFFFFFFF")
    let entries = try Self.entries([Self.chipInfo(version + maximum), Self.chipKey(maximum)])
    #expect(
      TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries)?.keyIdentifier
        == UInt32.max)
  }

  @Test
  internal func onlyAmbiguousKeysAreExcluded() throws {
    let first = WireHex.data("020101")
    let second = WireHex.data("020102")
    let info = Self.chipInfo(first + first)
    let key = Self.chipKey(first)
    let other = Self.chipKey(second)
    let entries = try Self.entries([info, key, other, other])
    #expect(
      TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries)?.keyIdentifier == 1)
    let duplicate = try Self.entries([info, key, key, other])
    #expect(TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: duplicate) == nil)
  }

  @Test
  internal func unknownCanonicalOidIsPreserved() throws {
    let large = WireHex.data("2A8280808080808080808000")
    let malformed = WireHex.data("2A8000")
    let entries = try Self.entries(
      [large, malformed].map { content in
        DerEncoder.sequence([DerEncoder.tlv(DerValues.tagObjectIdentifier, content)])
      })
    #expect(entries == [.other(oid: large)])
  }

  @Test
  internal func namedCurveInSlicedKeyContent() throws {
    let algorithm = DerEncoder.sequence([
      DerEncoder.objectIdentifier("1.2.840.10045.2.1"),
      DerEncoder.objectIdentifier("1.2.840.10045.3.1.7"),
    ])
    let spki = DerEncoder.sequence([algorithm, WireHex.data("0303000401")])
    var reader = DerReader(spki)
    let item = reader.next()
    let key = try #require(item)
    let content = spki[key.content]
    #expect(content.startIndex > 0)
    #expect(ChipAuthenticationPublicKey(subjectPublicKeyInfoContent: content) != nil)
  }

  @Test
  internal func malformedDhParametersDoNotDisplaceAnEcKey() throws {
    let algorithm = DerEncoder.objectIdentifier("1.2.840.10046.2.1")
    let parameters = WireHex.data("300902011702010202010B")
    let bits = WireHex.data("030400020105")
    let reference = DerEncoder.integer(1)
    let info = Self.chipInfo(reference + reference)
    let key = Self.chipKey(reference)
    func dhKey(_ domain: Data, _ value: Data) -> Data {
      let spki = DerEncoder.sequence([DerEncoder.sequence([algorithm, domain]), value])
      return DerEncoder.sequence([
        DerEncoder.objectIdentifier("0.4.0.127.0.7.2.2.1.1"), spki, reference,
      ])
    }
    for bad in [dhKey(DerEncoder.null(), bits), dhKey(parameters, WireHex.data("03020005"))] {
      let entries = try Self.entries([info, key, bad])
      #expect(TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries) != nil)
    }
    let duplicate = try Self.entries([info, key, dhKey(parameters, bits)])
    #expect(TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: duplicate) == nil)
  }

  @Test
  internal func ecdhRequiresAnEcSubjectPublicKey() throws {
    let rsa = DerEncoder.sequence([
      DerEncoder.objectIdentifier("1.2.840.113549.1.1.1"), DerEncoder.null(),
    ])
    let key = DerEncoder.sequence([rsa, WireHex.data("0303000401")])
    let mislabeled = DerEncoder.sequence([
      DerEncoder.tlv(DerValues.tagObjectIdentifier, Self.idPkEcdhOid), key,
    ])
    let info = Self.chipInfo(DerEncoder.integer(1))
    let badDh = DerEncoder.sequence([DerEncoder.objectIdentifier("0.4.0.127.0.7.2.2.1.1"), key])
    let valid = try Self.entries([info, Self.chipKey(), badDh])
    #expect(TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: valid) != nil)
    let entries = try Self.entries([info, mislabeled])
    #expect(TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries) == nil)
  }
}

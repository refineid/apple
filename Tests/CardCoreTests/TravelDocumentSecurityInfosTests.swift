// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// EF.DG14 `SecurityInfos` parsing (explicit ECParameters + `keyId` pairing)
/// and Chip Authentication v1 ECDH-AES-256 over `brainpoolP384r1` with MSE
/// tag `84h` key reference and SM key rotation.
@Suite
internal struct TravelDocumentSecurityInfosTests {
  /// Minimal mock card that verifies MSE:Set AT + GA under initial PACE keys,
  /// then rotates to the CA-derived keys for the post-rekey DG1 SFI probe.
  private final class ChipAuthMockCard: CardChannel {
    private static let statusSuccess = Data([0x90, 0x00])
    private static let dg1HeaderProbe = Data([0x61, 0x5B, 0x5F, 0x1F])

    private let phase1: SecureMessagingMirrorCard
    private let phase2: SecureMessagingMirrorCard
    private var step = 0

    var readChunkLength: ReadChunkLength { .plain }
    private(set) var capturedMseData = Data()
    private(set) var probeReceivedAfterRekey = false

    init(
      initialKenc: Data,
      initialKmac: Data,
      rotatedKenc: Data,
      rotatedKmac: Data
    ) {
      self.phase1 = SecureMessagingMirrorCard(
        encryptionKey: initialKenc,
        macKey: initialKmac,
        responses: [
          (payload: Data(), statusWord: Self.statusSuccess),
          (payload: Data(), statusWord: Self.statusSuccess),
        ],
        fault: .honest
      )
      self.phase2 = SecureMessagingMirrorCard(
        encryptionKey: rotatedKenc,
        macKey: rotatedKmac,
        responses: [
          (payload: Self.dg1HeaderProbe, statusWord: Self.statusSuccess)
        ],
        fault: .honest
      )
    }

    func transmit(_ payload: Data) throws -> Data {
      defer { step += 1 }
      if step == 0 {
        let answer = try phase1.transmit(payload)
        capturedMseData = phase1.recoveredCommandData[0]
        return answer
      }
      if step == 1 {
        return try phase1.transmit(payload)
      }
      probeReceivedAfterRekey = true
      return try phase2.transmit(payload)
    }
  }

  // BSI TR-03110-3 A.1.1.2-3, independently encoded identifier octets.
  private static let idEcPublicKeyOid = WireHex.data("2A8648CE3D0201")
  internal static let idPkEcdhOid = WireHex.data("04007F000702020102")
  internal static let idCaEcdh3DesOid = WireHex.data("04007F00070202030201")
  internal static let idCaEcdhAes256Oid = WireHex.data("04007F00070202030204")

  internal static var sampleEcSpki: Data {
    explicitEcSpki(version: 1, unusedBits: 0, extraParam: false)
  }

  private static func explicitEcSpki(
    version: UInt8,
    unusedBits: UInt8,
    extraParam: Bool,
    point: Data = Data([0x04]) + Data("point".utf8)
  ) -> Data {
    var params: [Data] = [
      DerEncoder.tlv(0x02, Data([version])),
      DerEncoder.sequence([
        DerEncoder.tlv(0x06, Self.idEcPublicKeyOid),
        DerEncoder.tlv(0x02, Data("p".utf8)),
      ]),
      DerEncoder.sequence([
        DerEncoder.octetString(Data("p".utf8)),
        DerEncoder.octetString(Data("p".utf8)),
      ]),
      DerEncoder.octetString(Data("base".utf8)),
      DerEncoder.tlv(0x02, Data("ord".utf8)),
      DerEncoder.tlv(0x02, Data([0x01])),
    ]
    if extraParam {
      params.append(DerEncoder.tlv(0x02, Data([0x01])))
    }
    let algId = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idEcPublicKeyOid),
      DerEncoder.sequence(params),
    ])
    let bitString = DerEncoder.tlv(0x03, Data([unusedBits]) + point)
    return DerEncoder.sequence([algId, bitString])
  }

  @Test
  internal func dg14AcceptsExplicitEcParametersAndRejectsMalformedKeys() throws {
    let caValid = Self.chipInfo(DerEncoder.integer(1))
    let pkExplicitOk = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idPkEcdhOid),
      Self.explicitEcSpki(version: 1, unusedBits: 0, extraParam: false),
    ])
    let pkBadVersion = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idPkEcdhOid),
      Self.explicitEcSpki(version: 2, unusedBits: 0, extraParam: false),
    ])
    let pkNonZeroUnused = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idPkEcdhOid),
      Self.explicitEcSpki(version: 1, unusedBits: 1, extraParam: false),
    ])
    let pkExtraField = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idPkEcdhOid),
      Self.explicitEcSpki(version: 1, unusedBits: 0, extraParam: true),
    ])
    let pkMissingParams = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idPkEcdhOid),
      DerEncoder.sequence([
        DerEncoder.sequence([DerEncoder.tlv(0x06, Self.idEcPublicKeyOid)]),
        DerEncoder.tlv(0x03, Data([0x00, 0x04])),
      ]),
    ])

    let setBody =
      pkBadVersion + pkNonZeroUnused + pkExtraField + pkMissingParams + caValid + pkExplicitOk
    let dg14 = DerEncoder.tlv(0x6E, DerEncoder.tlv(0x31, setBody))

    let entries = try TravelDocumentSecurityInfos.parse(dataGroup14: dg14)
    #expect(entries.count == 2)

    let inputs = try #require(
      TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries)
    )
    #expect(inputs.protocolOid == Self.idCaEcdhAes256Oid)
    #expect(inputs.protocolLabel == "id-CA-ECDH-AES-CBC-CMAC-256")
    #expect(inputs.keyIdentifier == nil)
    #expect(inputs.publicKeyPoint == Data([0x04]) + Data("point".utf8))
  }

  @Test
  internal func dg14PairsProtocolAndKeyByKeyIdentifier() throws {
    let decoyPoint = Data([0x04]) + Data(repeating: 0x11, count: 64)
    let targetPoint = Data([0x04]) + Data(repeating: 0x22, count: 96)

    let pk1 = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idPkEcdhOid),
      Self.explicitEcSpki(version: 1, unusedBits: 0, extraParam: false, point: decoyPoint),
      DerEncoder.tlv(0x02, Data([0x01])),
    ])
    let pk2 = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idPkEcdhOid),
      Self.explicitEcSpki(version: 1, unusedBits: 0, extraParam: false, point: targetPoint),
      DerEncoder.tlv(0x02, Data([0x02])),
    ])
    let ca3Des = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idCaEcdh3DesOid),
      DerEncoder.tlv(0x02, Data([0x01])),
      DerEncoder.tlv(0x02, Data([0x01])),
    ])
    let caAes256 = DerEncoder.sequence([
      DerEncoder.tlv(0x06, Self.idCaEcdhAes256Oid),
      DerEncoder.tlv(0x02, Data([0x01])),
      DerEncoder.tlv(0x02, Data([0x02])),
    ])

    let dg14 = DerEncoder.tlv(0x6E, DerEncoder.tlv(0x31, pk1 + pk2 + ca3Des + caAes256))
    let entries = try TravelDocumentSecurityInfos.parse(dataGroup14: dg14)
    let inputs = try #require(
      TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries)
    )

    #expect(inputs.protocolOid == Self.idCaEcdhAes256Oid)
    #expect(inputs.keyIdentifier == 2)
    #expect(inputs.publicKeyPoint == targetPoint)
  }

  @Test
  internal func chipAuthenticationSendsMseKeyIdRekeysAndVerifiesProbe() throws {
    let initialKenc = Data(repeating: 0x31, count: 32)
    let initialKmac = Data(repeating: 0x42, count: 32)
    let initialKeys = try #require(
      PaceSessionKeys(encryptionKey: initialKenc, macKey: initialKmac)
    )

    let cardScalar = try #require(U384(bigEndianBytes: Data(repeating: 0x07, count: 48)))
    let terminalScalar = try #require(U384(bigEndianBytes: Data(repeating: 0x09, count: 48)))
    let cardPublicKey = try #require(
      BrainpoolP384r1.multiplyGenerator(by: cardScalar).encodeUncompressed()
    )
    let terminalPublicKey = BrainpoolP384r1.multiplyGenerator(by: terminalScalar)
    let sharedHorizontal = try #require(
      BrainpoolP384r1.multiply(terminalPublicKey, by: cardScalar).affineX
    )
    let sharedSecret = CurvePoint<BrainpoolP384r1>.fieldBytes(sharedHorizontal)
    let rotatedKenc = PaceKeyDerivation.derivedKey(from: sharedSecret, for: .encryption)
    let rotatedKmac = PaceKeyDerivation.derivedKey(from: sharedSecret, for: .mac)

    let card = ChipAuthMockCard(
      initialKenc: initialKenc,
      initialKmac: initialKmac,
      rotatedKenc: rotatedKenc,
      rotatedKmac: rotatedKmac
    )
    let secureChannel = SecureMessagingChannel(wrapping: card, sessionKeys: initialKeys)
    let inputs = TravelDocumentSecurityInfos.ChipAuthenticationInputs(
      protocolOid: Self.idCaEcdhAes256Oid,
      protocolLabel: "id-CA-ECDH-AES-CBC-CMAC-256",
      publicKeyPoint: cardPublicKey,
      keyIdentifier: 2
    )
    let outcome = try ChipAuthentication.run(
      over: secureChannel,
      inputs: inputs,
      probeFile: .machineReadableZone,
      scalarSource: PaceEphemeralScalarSource { terminalScalar }
    )

    #expect(outcome == .verified(protocolLabel: "id-CA-ECDH-AES-CBC-CMAC-256"))
    let expectedMse =
      DerEncoder.tlv(0x80, Self.idCaEcdhAes256Oid) + DerEncoder.tlv(0x84, Data([0x02]))
    #expect(card.capturedMseData == expectedMse)
    #expect(card.probeReceivedAfterRekey)
  }
}

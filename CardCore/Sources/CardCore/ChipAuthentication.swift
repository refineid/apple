// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Chip Authentication v1 ECDH-AES-256 over `brainpoolP384r1`
/// (BSI TR-03110-3 section 3.4; ICAO Doc 9303 Part 11 section 6.2).
///
/// Proves the eMRTD chip holds the private key matching `EF.DG14`'s public key
/// and rotates the active ``SecureMessagingChannel`` keys to fresh AES-256
/// keys derived from the ephemeral ECDH agreement, verified by a post-rekey
/// SM-MAC'd SFI `READ BINARY` probe.
public enum ChipAuthentication {
  /// Outcome of one Chip Authentication round-trip.
  public enum Outcome: Equatable, Sendable {
    /// `GENERAL AUTHENTICATE` was refused by the card; PACE keys stay intact.
    case generalAuthenticateRejected(StatusWord)

    /// `MSE:Set AT` was refused by the card; PACE keys stay intact.
    case mseRejected(StatusWord)

    /// `EF.DG14` did not advertise a supported CA suite and matching key.
    case noSupportedProtocol

    /// The `EF.DG14` public key was not a valid `brainpoolP384r1` point.
    case unsupportedCurve

    /// Key rotation succeeded, but the post-rekey SM probe failed; channel is poisoned.
    case verificationFailed(String)

    /// CA succeeded and the post-rekey SM probe verified under the rotated keys.
    case verified(protocolLabel: String)
  }

  /// Drives Chip Authentication v1 over an established ``SecureMessagingChannel``.
  ///
  /// When `inputs.keyIdentifier` is present, includes BSI TR-03110-3 Annex
  /// B.11.1 private-key-reference tag `84h` in `MSE:Set AT` so multi-key cards
  /// select the matching CA key.
  public static func run(
    over channel: SecureMessagingChannel,
    inputs: TravelDocumentSecurityInfos.ChipAuthenticationInputs,
    probeFile: ShortFileIdentifier = .machineReadableZone,
    scalarSource: PaceEphemeralScalarSource = .secureRandom
  ) throws -> Outcome {
    guard inputs.protocolOid == Data(TravelDocumentValues.chipAuthenticationEcdhAes256Oid) else {
      return .noSupportedProtocol
    }
    guard let chipPublicKey = CurvePoint<BrainpoolP384r1>.decodeUncompressed(inputs.publicKeyPoint)
    else {
      return .unsupportedCurve
    }
    guard
      let mseApdu = buildMseSetAt(
        protocolOid: inputs.protocolOid,
        keyIdentifier: inputs.keyIdentifier
      )
    else {
      throw CardOperationError.malformedResponse
    }
    let mseResponse = try transmitResponse(mseApdu, over: channel)
    guard mseResponse.statusWord == .success else {
      return .mseRejected(mseResponse.statusWord)
    }

    let terminalScalar = scalarSource.nextScalar(
      below: BrainpoolP384r1.order,
      byteCount: BrainpoolP384r1.coordinateByteCount
    )
    let terminalPublicKey = BrainpoolP384r1.multiplyGenerator(by: terminalScalar)
    guard
      let encodedTerminalKey = terminalPublicKey.encodeUncompressed(),
      encodedTerminalKey != inputs.publicKeyPoint
    else {
      return .unsupportedCurve
    }
    guard let generalAuthApdu = buildGeneralAuthenticate(terminalPublicKey: encodedTerminalKey)
    else {
      throw CardOperationError.malformedResponse
    }
    let generalAuthResponse = try transmitResponse(generalAuthApdu, over: channel)
    guard generalAuthResponse.statusWord == .success else {
      return .generalAuthenticateRejected(generalAuthResponse.statusWord)
    }

    let sharedPoint = BrainpoolP384r1.multiply(chipPublicKey, by: terminalScalar)
    guard let sharedHorizontal = sharedPoint.affineX else {
      return .unsupportedCurve
    }
    let sharedSecret = CurvePoint<BrainpoolP384r1>.fieldBytes(sharedHorizontal)
    try channel.rekey(fromSharedSecret: sharedSecret)

    return verifyPostRekeyChannel(channel, probeFile: probeFile, label: inputs.protocolLabel)
  }

  /// Encodes `keyIdentifier` as minimal non-empty big-endian unsigned octets
  /// for `MSE:Set AT` tag `84h` (BSI TR-03110-3 Annex B.11.1).
  internal static func encodeKeyIdentifier(_ keyIdentifier: UInt32) -> Data {
    var bigEndian = keyIdentifier.bigEndian
    let raw = withUnsafeBytes(of: &bigEndian) { Array($0) }
    let firstNonZero = raw.firstIndex { $0 != 0 } ?? (raw.count - 1)
    return Data(raw[firstNonZero...])
  }

  private static func buildMseSetAt(protocolOid: Data, keyIdentifier: UInt32?) -> Data? {
    guard
      var body = DerTlvRecord.encoded(
        tag: TravelDocumentValues.mechanismOrKeyTag,
        value: protocolOid
      )
    else {
      return nil
    }
    if let keyIdentifier {
      guard
        let keyRef = DerTlvRecord.encoded(
          tag: TravelDocumentValues.chipAuthenticationKeyIdTag,
          value: encodeKeyIdentifier(keyIdentifier)
        )
      else {
        return nil
      }
      body.append(keyRef)
    }
    guard let lengthByte = UInt8(exactly: body.count) else { return nil }
    var command = Data([
      Iso7816Values.classInterindustry,
      Iso7816Values.insManageSecurityEnvironment,
      TravelDocumentValues.chipAuthenticationMseP1,
      PaceValues.mseSetAuthenticationTemplateP2,
      lengthByte,
    ])
    command.append(body)
    return command
  }

  private static func buildGeneralAuthenticate(terminalPublicKey: Data) -> Data? {
    guard
      let template = PaceDataObject.dynamicAuthenticationData(
        contextTag: TravelDocumentValues.mechanismOrKeyTag,
        value: terminalPublicKey
      )
    else {
      return nil
    }
    return PaceCommand.generalAuthenticate(
      template: template,
      classByte: Iso7816Values.classInterindustry
    )
  }

  private static func transmitResponse(
    _ payload: Data,
    over channel: SecureMessagingChannel
  ) throws -> ResponseApdu {
    let raw = try channel.transmit(payload)
    guard let response = ResponseApdu(raw: raw) else {
      throw CardOperationError.malformedResponse
    }
    return response
  }

  private static func verifyPostRekeyChannel(
    _ channel: SecureMessagingChannel,
    probeFile: ShortFileIdentifier,
    label: String
  ) -> Outcome {
    guard
      let probeLength = ExpectedResponseLength(
        count: TravelDocumentValues.chipAuthenticationProbeLength
      )
    else {
      channel.poison()
      return .verificationFailed("invalid probe length")
    }
    let probe = CommandApdu.readBinary(
      shortFile: probeFile,
      offset: 0,
      expectedLength: probeLength
    )
    do {
      let response = try transmitResponse(probe.encoded, over: channel)
      if response.statusWord == .success {
        return .verified(protocolLabel: label)
      }
      channel.poison()
      return .verificationFailed(
        String(format: "post-rekey probe returned %04X", response.statusWord.encoded)
      )
    } catch {
      channel.poison()
      return .verificationFailed(String(describing: error))
    }
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// Active Authentication (ICAO Doc 9303 Part 11 section 6.1).
///
/// Sends an 8-byte host challenge via `INTERNAL AUTHENTICATE` over an
/// established channel and verifies the chip's ISO/IEC 9796-2 DS1 signature
/// against the RSA public key published in `EF.DG15`.
public enum ActiveAuthentication {
  /// Outcome of one Active Authentication round-trip.
  public enum Outcome: Equatable, Sendable {
    /// Card refused `INTERNAL AUTHENTICATE` with a non-success status word.
    case cardRejected(StatusWord)

    /// Signature failed ISO/IEC 9796-2 DS1 verification against `EF.DG15`.
    case signatureInvalid(Iso9796Ds1.Failure)

    /// Signature verified against `EF.DG15`'s RSA public key.
    case verified(hash: Iso9796Ds1.HashAlgorithm, recoverableMessageLength: Int)
  }

  /// Runs an Active Authentication round-trip against `channel` using
  /// `publicKey`.
  ///
  /// Pass an explicit 8-byte `challenge` only from deterministic unit tests;
  /// production callers omit it to draw fresh OS randomness.
  public static func run(
    over channel: any CardChannel,
    publicKey: Iso9796Ds1.RsaPublicKey,
    challenge: Data? = nil
  ) throws -> Outcome {
    let challengeBytes = try challenge ?? randomChallenge()
    guard let command = CommandApdu.activeAuthenticationChallenge(challengeBytes) else {
      throw CardOperationError.malformedResponse
    }
    let response = try ContinuedResponse.transmitting(command.encoded, over: channel)
    guard response.statusWord == .success else {
      return .cardRejected(response.statusWord)
    }
    do {
      let recovered = try Iso9796Ds1.verify(
        publicKey: publicKey,
        challenge: challengeBytes,
        signature: response.payload
      )
      return .verified(
        hash: recovered.hash,
        recoverableMessageLength: recovered.recoverableMessage.count
      )
    } catch let failure as Iso9796Ds1.Failure {
      return .signatureInvalid(failure)
    }
  }

  private static func randomChallenge() throws -> Data {
    var bytes = Data(count: TravelDocumentValues.activeAuthenticationChallengeLength)
    let status = bytes.withUnsafeMutableBytes { pointer -> OSStatus in
      guard let base = pointer.baseAddress else { return errSecParam }
      return SecRandomCopyBytes(
        kSecRandomDefault,
        TravelDocumentValues.activeAuthenticationChallengeLength,
        base
      )
    }
    guard status == errSecSuccess else {
      throw CardOperationError.malformedResponse
    }
    return bytes
  }
}

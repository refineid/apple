// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security

/// ISO/IEC 9796-2 Digital Signature Scheme 1 verification with message
/// recovery, used by ICAO Doc 9303 Part 11 Active Authentication.
public enum Iso9796Ds1 {
  /// Hash algorithm decoded from an ISO/IEC 9796-2 DS1 trailer.
  public enum HashAlgorithm: Equatable, Sendable {
    /// Legacy implicit SHA-1 trailer (`BCh`).
    case sha1
    /// Explicit SHA-256 trailer (`34h CCh`).
    case sha256
    /// Explicit SHA-384 trailer (`36h CCh`).
    case sha384
    /// Explicit SHA-512 trailer (`35h CCh`).
    case sha512

    /// Output digest width in bytes.
    public var digestLength: Int {
      switch self {
      case .sha1:
        Insecure.SHA1.byteCount

      case .sha256:
        SHA256.byteCount

      case .sha384:
        SHA384.byteCount

      case .sha512:
        SHA512.byteCount
      }
    }

    /// Computes this hash over `data`.
    internal func digest(_ data: Data) -> Data {
      switch self {
      case .sha1:
        Data(Insecure.SHA1.hash(data: data))

      case .sha256:
        Data(SHA256.hash(data: data))

      case .sha384:
        Data(SHA384.hash(data: data))

      case .sha512:
        Data(SHA512.hash(data: data))
      }
    }
  }

  /// Recovered message from a verified ISO/IEC 9796-2 DS1 signature.
  public struct Recovered: Equatable, Sendable {
    /// Hash algorithm decoded from the trailer.
    public let hash: HashAlgorithm

    /// Recoverable chip random padding `M1`.
    public let recoverableMessage: Data
  }

  /// Reason an ISO/IEC 9796-2 DS1 verification failed.
  public enum Failure: Error, Equatable, Sendable {
    /// Embedded hash disagreed with `H(M1 || challenge)`.
    case badDigest
    /// RSA key could not be loaded by the platform crypto layer.
    case badModulus
    /// Recovered representative did not match ISO/IEC 9796-2 DS1 framing.
    case badPadding
    /// Signature length mismatched or numeric value was not below modulus.
    case signatureOutOfRange
  }

  private static let leadingLength = 1
  private static let implicitTrailerLength = 1
  private static let explicitTrailerLength = 2

  /// Verifies `signature` over `challenge` against `publicKey`.
  public static func verify(
    publicKey: RsaPublicKey,
    challenge: Data,
    signature: Data
  ) throws -> Recovered {
    let recovered = try rawRecover(publicKey: publicKey, signature: signature)
    return try verifyRecovered(recovered, challenge: challenge)
  }

  /// Verifies an already-recovered RSA message representative against
  /// ISO/IEC 9796-2 DS1 framing and `challenge`.
  internal static func verifyRecovered(_ recovered: Data, challenge: Data) throws -> Recovered {
    let minimumLength =
      Self.leadingLength + HashAlgorithm.sha1.digestLength + Self.implicitTrailerLength
    let bytes = Array(recovered)
    guard
      bytes.count >= minimumLength,
      bytes.first == TravelDocumentValues.iso9796LeadingByte
    else {
      throw Failure.badPadding
    }
    let (hash, trailerLength) = try decodeTrailer(in: recovered)
    let footerLength = Self.leadingLength + hash.digestLength + trailerLength
    guard bytes.count >= footerLength else {
      throw Failure.badPadding
    }
    let hashEnd = bytes.count - trailerLength
    let messageEnd = hashEnd - hash.digestLength
    let recoverableMessage = Data(bytes[Self.leadingLength..<messageEnd])
    let embeddedHash = Data(bytes[messageEnd..<hashEnd])
    var message = recoverableMessage
    message.append(challenge)
    let computed = hash.digest(message)
    guard ConstantTimeComparison.equal(computed, embeddedHash) else {
      throw Failure.badDigest
    }
    return Recovered(hash: hash, recoverableMessage: recoverableMessage)
  }

  private static func decodeTrailer(
    in bytes: Data
  ) throws -> (hash: HashAlgorithm, length: Int) {
    let lastIndex = bytes.index(before: bytes.endIndex)
    switch bytes[lastIndex] {
    case TravelDocumentValues.iso9796ImplicitSha1Trailer:
      return (.sha1, Self.implicitTrailerLength)

    case TravelDocumentValues.iso9796ExplicitTrailerEnd:
      let hfiByte = bytes[bytes.index(before: lastIndex)]
      switch hfiByte {
      case TravelDocumentValues.hashIdentifierSha256:
        return (.sha256, Self.explicitTrailerLength)

      case TravelDocumentValues.hashIdentifierSha384:
        return (.sha384, Self.explicitTrailerLength)

      case TravelDocumentValues.hashIdentifierSha512:
        return (.sha512, Self.explicitTrailerLength)

      default:
        throw Failure.badPadding
      }

    default:
      throw Failure.badPadding
    }
  }

  private static func rawRecover(publicKey: RsaPublicKey, signature: Data) throws -> Data {
    guard
      signature.count == publicKey.modulus.count,
      signature.lexicographicallyPrecedes(publicKey.modulus)
    else {
      throw Failure.signatureOutOfRange
    }
    let attributes: [CFString: Any] = [
      kSecAttrKeyType: kSecAttrKeyTypeRSA,
      kSecAttrKeyClass: kSecAttrKeyClassPublic,
    ]
    guard
      let secKey = SecKeyCreateWithData(
        publicKey.pkcs1Der as CFData,
        attributes as CFDictionary,
        nil
      )
    else {
      throw Failure.badModulus
    }
    var error: Unmanaged<CFError>?
    guard
      let output = SecKeyCreateEncryptedData(
        secKey,
        .rsaEncryptionRaw,
        signature as CFData,
        &error
      ) as Data?
    else {
      throw Failure.badModulus
    }
    return output
  }
}

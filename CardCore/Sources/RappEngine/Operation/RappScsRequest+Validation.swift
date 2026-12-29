// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

extension RappScsRequest {
  /// Limits on evidence carried by one request (RAPP section 9.5).
  internal static let nonceBytes = 64...1_024
  internal static let maximumCompactBytes = 16_384
  private static let serviceSegments = 3
  private static let inputSegments = 2
  private static let printable = UInt8(ascii: " ")...UInt8(ascii: "~")
  private static let alphabet = Set(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8)

  /// Canonical tail symbols by segment length modulo four (RFC 4648 sections 3.5 and 5).
  ///
  /// A one-symbol tail is impossible.
  ///
  /// A two-symbol tail leaves four low
  /// bits unused and a three-symbol tail leaves two.
  ///
  /// All unused bits are zero.
  private static let finalSymbols: [Set<UInt8>] = [
    alphabet, [], Set("AQgw".utf8), Set("AEIMQUYcgkosw048".utf8),
  ]

  private var beginAlgorithm: RappSignatureAlgorithm {
    switch keyProfile {
    case .ecdsaP256:
      .ecdsaSha256
    case .ecdsaP384:
      .ecdsaSha384
    case .rsa2048, .rsa3072:
      .rsaPkcs1Sha256
    }
  }

  /// Each compact value is a bounded sequence of nonempty base64url segments.
  ///
  /// The custodian verifies the JOSE content and session agreement before consent.
  private static func compact(_ value: Data, segments: Int) -> Bool {
    guard value.count <= maximumCompactBytes else { return false }
    let parts = value.split(
      separator: UInt8(ascii: "."), maxSplits: segments, omittingEmptySubsequences: false)
    return parts.count == segments
      && parts.allSatisfy { part in
        guard let last = part.last, finalSymbols[part.count % finalSymbols.count].contains(last)
        else { return false }
        return part.allSatisfy(alphabet.contains)
      }
  }

  /// Admission checks shared by locally created requests and received frames.
  internal func validate() throws {
    try CardOperation.validateNamedDigest(
      binding.origin, keyProfile.engineProfile, algorithm.engineAlgorithm, digest)
    guard RappWebOrigin.accepts(binding.origin) else {
      throw CardOperationError.invalidDisplayContext
    }
    guard
      (binding.kind == .authentication)
        == (binding.authenticationFingerprint == binding.certificateFingerprint)
    else { throw CardOperationError.invalidField(field: "certificate_fingerprint") }
    guard algorithm != .ecdsaSha224, algorithm != .rsaPssSha256
    else { throw CardOperationError.invalidField(field: "algorithm") }
    try validateForm()
  }

  private func validateForm() throws {
    switch (binding.kind, binding.form) {
    case (.authentication, .challenge(let nonce)),
      (.authentication, .executeChallenge(let nonce, _)):
      guard Self.nonceBytes.contains(nonce.count),
        nonce.allSatisfy({ Self.printable.contains($0) && $0 != UInt8(ascii: ";") })
      else { throw CardOperationError.invalidField(field: "nonce") }
      // An execute challenge also signs the server key from the verified
      // agreement. Only the custodian with that live agreement can check it.
      if case .challenge = binding.form {
        try checkDigest(Data((binding.origin + ";").utf8) + nonce)
      }

    case (.signature, .document), (.signature, .executeDocument):
      return

    case (_, .begin(let serviceRequest, let signingInput)):
      guard algorithm == beginAlgorithm else {
        throw CardOperationError.invalidField(field: "algorithm")
      }
      guard Self.compact(serviceRequest, segments: Self.serviceSegments),
        Self.compact(signingInput, segments: Self.inputSegments)
      else { throw CardOperationError.invalidField(field: "begin") }
      try checkDigest(signingInput)

    case (.signature, .executeCMS(_, let documentDigest)):
      guard documentDigest.count == digest.count else {
        throw CardOperationError.invalidField(field: "document_digest")
      }

    default:
      throw CardOperationError.invalidField(field: "form")
    }
  }

  private func checkDigest(_ input: Data) throws {
    let expected: Data
    switch algorithm {
    case .ecdsaSha256, .rsaPkcs1Sha256:
      expected = Data(SHA256.hash(data: input))
    case .ecdsaSha384, .rsaPkcs1Sha384:
      expected = Data(SHA384.hash(data: input))
    case .ecdsaSha512, .rsaPkcs1Sha512:
      expected = Data(SHA512.hash(data: input))
    case .ecdsaSha224, .rsaPssSha256:
      throw CardOperationError.invalidField(field: "algorithm")
    }
    guard digest == expected else { throw CardOperationError.invalidField(field: "digest") }
  }
}

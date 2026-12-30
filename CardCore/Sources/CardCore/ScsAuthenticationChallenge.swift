// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The origin-bound challenge rule for authentication-key signs.
///
/// The authentication certificate is an authentication-purpose key,
/// so the SCS refuses to sign arbitrary bytes with it: the content must
/// be `origin;nonce`, where `origin` matches the request's `Origin`
/// header byte for byte and `nonce` is at least 64 octets of caller
/// randomness containing no `;` separator (DVV SCS specification v1.3
/// §2.1, §3.7). Forbidding `;` in `nonce` also keeps the plain JSON
/// `/sign` path from forging a three-field `origin;nonce;serverKey`
/// transaction challenge.
public enum ScsAuthenticationChallenge {
  internal enum Invalid: Error {
    case binding
    case encoding
    case extraField
    case separator
    case shortNonce
  }

  /// Why `content` is not an acceptable challenge, or nil when it is.
  public static func refusal(content: Data, origin: String?) -> String? {
    guard let origin else {
      return "missing Origin header"
    }
    if let originRefusal = ScsOriginPolicy.refusal(forPresentOrigin: origin) {
      return originRefusal
    }
    do {
      _ = try nonce(in: content, origin: origin, serverKey: nil)
      return nil
    } catch {
      switch error {
      case .encoding:
        return "challenge must be UTF-8 (origin;nonce)"
      case .separator:
        return "challenge missing ; separator (expected origin;nonce)"
      case .binding:
        return "challenge origin does not match request Origin"
      case .extraField:
        return "challenge nonce must not contain ;"
      case .shortNonce:
        return "challenge nonce too short (minimum 64 octets)"
      }
    }
  }

  /// Parse the original UTF-8 bytes so that a BOM, a Unicode equivalent
  /// spelling or a combining mark cannot change a protocol field boundary.
  internal static func nonce(
    in content: Data, origin: String, serverKey: String?
  ) throws(Invalid) -> Data {
    guard String(validating: content, as: UTF8.self) != nil else { throw .encoding }
    let delimiter = UInt8(ascii: ";")
    guard let separator = content.firstIndex(of: delimiter) else { throw .separator }
    guard content[..<separator].elementsEqual(origin.utf8) else { throw .binding }
    var nonce = content[content.index(after: separator)...]
    if let serverKey {
      guard let last = nonce.lastIndex(of: delimiter),
        nonce[nonce.index(after: last)...].elementsEqual(serverKey.utf8)
      else { throw .binding }
      nonce = nonce[..<last]
    }
    guard !nonce.contains(delimiter) else { throw .extraField }
    guard nonce.count >= ScsValues.nonceMinimumLength else { throw .shortNonce }
    return nonce
  }
}

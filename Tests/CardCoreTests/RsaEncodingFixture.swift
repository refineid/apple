// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// Independent EMSA-PKCS1-v1_5 wire examples from RFC 8017 section 9.2.
internal enum RsaEncodingFixture {
  /// Same digest width, different algorithm identifiers (section 9.2, note 1).
  internal static let sha256 = WireHex.data("3031300D060960864801650304020105000420")
  internal static let sha512TruncatedTo256 = WireHex.data("3031300D060960864801650304020605000420")

  /// Block grammar in section 9.2 steps 4 and 5.
  private static let header = WireHex.data("0001")
  private static let padding: UInt8 = 0xFF
  private static let separator = WireHex.data("00")

  /// RFC 8017 section 9.2, step 4.
  private static let minimumPaddingSize = 8

  internal static let digest = Data(SHA256.hash(data: Data("card signing test".utf8)))

  /// Interrupt PS both before and after the required run of FF octets.
  internal static var prematureSeparators: [Data] {
    [0, minimumPaddingSize].map { validPadding in
      var encoded = block(.rsa2048)
      encoded.replaceSubrange(
        (header.count + validPadding)..<(header.count + validPadding + separator.count),
        with: separator)
      return encoded
    }
  }

  internal static func block(_ key: SignatureFixture) -> Data {
    block(key, prefix: sha256, digest: digest)
  }

  internal static func block(_ key: SignatureFixture, prefix: Data, digest: Data) -> Data {
    let trailer = separator + prefix + digest
    let paddingSize = key.signatureBytes - header.count - trailer.count
    return header + Data(repeating: padding, count: paddingSize) + trailer
  }
}

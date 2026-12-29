// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Estonian eID command APDU constructors split from `CommandApdu.swift`.
extension CommandApdu {
  /// SELECT main file with no data field (`00 A4 00 0C`), as used by
  /// EstEID 2018 IAS-ECC (ID1 Developer Guide 2025 section 9).
  public static func selectMainFileNoData() -> Self {
    Self(
      encoded: Data([
        Iso7816Values.classInterindustry,
        Iso7816Values.insSelect,
        Iso7816Values.selectByFileIdP1,
        Iso7816Values.selectNoResponseP2,
      ])
    )
  }

  /// SELECT by path from the main file or application root (`00 A4 08 0C Lc <path>`).
  ///
  /// Used by EstEID 2025 for `ADF1:3411`, `ADF2:3421`, and `DFDD:5007`
  /// (ISO 7816-4 section 11.1.1; GED24035 section 8.5). Returns nil if `path`
  /// is empty or exceeds short-APDU Lc.
  public static func selectByPath(_ path: [FileIdentifier]) -> Self? {
    let capacity = Int(UInt8.max) / FileIdentifier.byteCount
    guard !path.isEmpty, path.count <= capacity else { return nil }
    let pathBytes = path.flatMap(\.bytes)
    let length = UInt8(pathBytes.count)
    var bytes: [UInt8] = [
      Iso7816Values.classInterindustry,
      Iso7816Values.insSelect,
      Iso7816Values.selectByPathFromMfP1,
      Iso7816Values.selectNoResponseP2,
      length,
    ]
    bytes.append(contentsOf: pathBytes)
    return Self(encoded: Data(bytes))
  }

  /// INTERNAL AUTHENTICATE over a pre-normalized P-384 digest
  /// (`00 88 00 00 <Lc> <digest> 00`, ID1 Developer Guide 2025 section 9.6).
  public static func internalAuthenticate(overDigest digest: Data) -> Self {
    var bytes: [UInt8] = [
      Iso7816Values.classInterindustry,
      Iso7816Values.insInternalAuthenticate,
      0,
      0,
      UInt8(digest.count),
    ]
    bytes.append(contentsOf: digest)
    bytes.append(Iso7816Values.expectedLengthMaximumEncoding)
    return Self(encoded: Data(bytes))
  }
}

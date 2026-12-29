// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Values of W3C XML 1.0 (Fifth Edition) the reader checks against.
internal enum XmlValues {
  /// The optional UTF-8 signature of a document (section 4.3.3).
  internal static let byteOrderMark = Data("\u{FEFF}".utf8)

  /// Radix of a hexadecimal character reference (section 4.1).
  internal static let hexadecimalRadix = 16

  /// Radix of a decimal character reference.
  internal static let decimalRadix = 10

  /// XML matches names by code point, without case folding or Unicode
  /// normalization (XML 1.0 section 1.2 and Namespaces in XML section 2.3).
  internal static func sameSpelling(_ lhs: String?, _ rhs: String?) -> Bool {
    guard let lhs, let rhs else { return lhs == nil && rhs == nil }
    return lhs.utf8.elementsEqual(rhs.utf8)
  }

  /// One namespace-free name part.
  internal static func isNamePart(_ name: String) -> Bool {
    guard let first = name.unicodeScalars.first, startsName(first) else { return false }
    return name.unicodeScalars.dropFirst().allSatisfy(continuesName)
  }

  /// XML 1.0 section 2.2, production 2.
  ///
  /// The gaps exclude surrogate code
  /// points and U+FFFE and U+FFFF even when a UTF-8 decoder accepts them.
  internal static func isCharacter(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar {
    case "\t", "\n", "\r", " "..."\u{D7FF}", "\u{E000}"..."\u{FFFD}", "\u{10000}"..."\u{10FFFF}":
      true

    default:
      false
    }
  }

  /// NameStartChar excluding the namespace separator (section 2.3,
  /// production 4 and Namespaces in XML 1.0 section 3, NCName).
  internal static func startsName(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar {
    case "A"..."Z", "_", "a"..."z",
      "\u{C0}"..."\u{D6}", "\u{D8}"..."\u{F6}", "\u{F8}"..."\u{2FF}",
      "\u{370}"..."\u{37D}", "\u{37F}"..."\u{1FFF}", "\u{200C}"..."\u{200D}",
      "\u{2070}"..."\u{218F}", "\u{2C00}"..."\u{2FEF}", "\u{3001}"..."\u{D7FF}",
      "\u{F900}"..."\u{FDCF}", "\u{FDF0}"..."\u{FFFD}", "\u{10000}"..."\u{EFFFF}":
      true

    default:
      false
    }
  }

  /// NameChar excluding the namespace separator (section 2.3, production 4a).
  internal static func continuesName(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar {
    case "-", ".", "0"..."9", "\u{B7}", "\u{300}"..."\u{36F}", "\u{203F}"..."\u{2040}":
      true

    default:
      startsName(scalar)
    }
  }
}

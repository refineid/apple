// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The HTTPS origin grammar for a fresh Web eID request (RAPP section 9.2).
internal enum RappWebOrigin {
  private static let scheme = "https://"
  private static let maximumLabelBytes = 63

  internal static func accepts(_ value: String) -> Bool {
    guard value.hasPrefix(scheme), value.unicodeScalars.allSatisfy(\.isASCII) else { return false }
    let parts = value.dropFirst(scheme.count).split(
      separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    guard let host = parts.first else { return false }
    if parts.count > 1 {
      let port = parts[1]
      guard port.first != "0", port.allSatisfy(\.isNumber), UInt16(port) != nil else {
        return false
      }
    }
    return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
      !label.isEmpty && label.utf8.count <= maximumLabelBytes
        && label.first != "-" && label.last != "-"
        && label.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }
    }
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Network

/// A validated HTTPS origin keeps its wire spelling separate from the
/// site identity used for the prompt budget (RFC 6454 sections 4-6).
internal struct ScsWebOrigin {
  internal enum Host: Hashable, Sendable {
    case ipv6(Data)
    case name(String)
  }

  internal struct Site: Hashable, Sendable {
    internal let host: Host
    internal let port: UInt16
  }

  internal enum Refusal: String, Error {
    case characters = "Origin contains disallowed characters"
    case insecure =
      "Origin uses http instead of https; insecure web pages cannot use the signing service"
    case invalid = "Origin must be a valid https:// web origin"
    case length = "Origin exceeds maximum length"
    case scheme = "Origin must use the https:// scheme"
  }

  private static let httpsPrefix = "https://"

  internal let serialized: String
  internal let site: Site

  internal init(_ origin: String) throws(Refusal) {
    guard origin.utf8.count <= ScsValues.originMaximumOctets else { throw .length }
    guard origin.unicodeScalars.allSatisfy({ $0.isASCII && !ScsOriginPolicy.isHidden($0) }) else {
      throw .characters
    }
    if origin.lowercased().hasPrefix("http://") { throw .insecure }
    guard origin.hasPrefix(Self.httpsPrefix) else { throw .scheme }
    let authority = origin.dropFirst(Self.httpsPrefix.count)
    guard let identity = Self.parse(authority) else { throw .invalid }
    site = identity
    serialized = origin
  }

  /// The scheme is fixed, so the normalized host and effective port
  /// identify a site.
  ///
  /// Never use this spelling for CORS or signed bytes.
  private static func parse(_ authority: Substring) -> Site? {
    let host: Host
    let suffix: Substring
    if authority.first == "[" {
      guard let closing = authority.firstIndex(of: "]") else { return nil }
      let literal = authority[..<closing].dropFirst()
      guard !literal.contains("%"), let address = IPv6Address(String(literal)) else {
        return nil
      }
      host = .ipv6(address.rawValue)
      suffix = authority[authority.index(after: closing)...]
    } else {
      let name = authority.prefix { $0 != ":" }
      guard validName(name) else { return nil }
      host = .name(name.lowercased())
      suffix = authority[name.endIndex...]
    }
    if suffix.isEmpty { return Site(host: host, port: NWEndpoint.Port.https.rawValue) }
    let digits = suffix.dropFirst()
    guard suffix.first == ":", digits.first != "0", digits.allSatisfy(\.isNumber),
      let port = UInt16(digits), port > 0
    else { return nil }
    return Site(host: host, port: port)
  }

  /// Each dot replaces a length octet.
  ///
  /// The first length and terminating
  /// root octets are additional to the ASCII presentation (RFC 1035).
  private static func validName(_ host: Substring) -> Bool {
    guard !host.isEmpty, host.utf8.count < ScsValues.dnsNameMaximumOctets
    else { return false }
    let labels = host.split(separator: ".", omittingEmptySubsequences: false)
    let wireSize = labels.reduce(1) { $0 + 1 + $1.utf8.count }
    guard wireSize <= ScsValues.dnsNameMaximumOctets,
      labels.allSatisfy({ label in
        !label.isEmpty && label.utf8.count <= ScsValues.dnsLabelMaximumOctets
          && label.first != "-" && label.last != "-"
          && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
      })
    else { return false }
    // WHATWG URL, "ends in a number": a browser interprets numeric
    // endings as IPv4. Accept only the canonical dotted-decimal spelling.
    guard let last = labels.last else { return false }
    let hexadecimal =
      last.lowercased().hasPrefix("0x")
      && last.dropFirst("0x".count).allSatisfy(\.isHexDigit)
    if !hexadecimal, !last.allSatisfy(\.isNumber) { return true }
    guard let address = IPv4Address(String(host)) else { return false }
    return address.rawValue.map { String($0) }.joined(separator: ".") == host
  }
}

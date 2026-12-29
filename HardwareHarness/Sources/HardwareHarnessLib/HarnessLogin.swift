// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A deliberate, single-use HTTPS client-certificate probe.
///
/// A passing probe observes a credential offer and a successful HTTP response.
/// Only the relying party can say whether a particular user was signed in.
public struct HarnessLogin: Equatable, Sendable {
  internal struct Target: Equatable, Sendable {
    // RFC 9110, section 4.2.2, defines the default HTTPS port.
    private static let defaultPort = 443

    private static var invalid: HarnessError {
      .invalidUsage("Expected a direct HTTPS endpoint without credentials, query or fragment.")
    }

    internal let label: String
    internal let url: URL
    private let host: String
    private let port: Int

    internal init(label: String, address: String) throws {
      guard
        let parsed = URL(string: address, encodingInvalidCharacters: false),
        parsed.scheme?.lowercased() == "https",
        let hostname = parsed.host(), !hostname.isEmpty,
        parsed.user() == nil, parsed.password() == nil, parsed.fragment() == nil,
        parsed.query() == nil, !address.contains("\\")
      else { throw Self.invalid }
      // Never default an empty or overflowing explicit port to HTTPS.
      let scheme = "https://"
      let authority = address.dropFirst(scheme.count).prefix { $0 != "/" }
      guard address.lowercased().hasPrefix(scheme), !hostname.contains("%"),
        authority.prefix(hostname.count).lowercased() == hostname.lowercased()
      else { throw Self.invalid }
      let suffix = authority.dropFirst(hostname.count)
      if suffix.isEmpty {
        guard parsed.port == nil else { throw Self.invalid }
        port = Self.defaultPort
      } else {
        let digits = suffix.dropFirst()
        guard suffix.first == ":", digits.allSatisfy({ $0.isASCII && $0.isNumber }),
          let explicit = UInt16(digits), explicit > 0, Int(explicit) == parsed.port
        else { throw Self.invalid }
        port = Int(explicit)
      }
      self.label = label
      url = parsed
      host = hostname.lowercased()
    }

    internal func matches(scheme: String?, host: String, port: Int) -> Bool {
      scheme?.lowercased() == "https" && self.host == host.lowercased() && self.port == port
    }

    internal func matches(_ response: URL) -> Bool {
      guard let hostname = response.host() else { return false }
      return matches(
        scheme: response.scheme, host: hostname, port: response.port ?? Self.defaultPort)
    }
  }

  private static let usage = "login --site card|suomi|all|<https-url> [--verbose]"
  internal let targets: [Target]
  internal let verbose: Bool

  internal init(arguments: ArraySlice<String>) throws {
    var selection: String?
    var detailed = false
    var options = arguments.makeIterator()
    while let option = options.next() {
      switch option {
      case "--site":
        guard selection == nil, let value = options.next(), !value.isEmpty else {
          throw HarnessError.invalidUsage(Self.usage)
        }
        selection = value
      case "--verbose", "-v":
        guard !detailed else { throw HarnessError.invalidUsage(Self.usage) }
        detailed = true
      default:
        throw HarnessError.invalidUsage(Self.usage)
      }
    }
    guard let selection else { throw HarnessError.invalidUsage(Self.usage) }
    targets = try Self.resolve(selection)
    verbose = detailed
  }

  private static func resolve(_ selection: String) throws -> [Target] {
    let card = try Target(label: "RefineID", address: "https://card.refineid.fi")
    let identification = try Target(label: "Suomi.fi", address: "https://tunnistus.suomi.fi")
    switch selection {
    case "card":
      return [card]
    case "suomi":
      return [identification]
    case "all":
      return [card, identification]
    default:
      return [try Target(label: "Custom endpoint", address: selection)]
    }
  }

  /// Offer the one current RefineID authentication identity to each requested site.
  public func run() async -> Bool {
    guard let identity = LoginIdentity.current() else {
      print("One unambiguous, current RefineID authentication identity is required.")
      return false
    }
    var passed = true
    for target in targets {
      let session = LoginSession(target: target, identity: identity)
      let result = await session.perform()
      print(result.summary(verbose: verbose))
      if !result.passed { passed = false }
    }
    return passed
  }
}

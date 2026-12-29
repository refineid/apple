// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// CLI argument parsing split from ``HarnessCommand``.
extension HarnessCommand {
  private struct ParsedFlags {
    var interface = HarnessInterface.contact
    var slotFilter: String?
    var canPath: String?
    var pin1Path: String?
    var pin2Path: String?
    var pukPath: String?
    var credsDir: String?
    var cardProfile: HarnessCardProfile?
    var role = CredentialRole.pin1
    var allowDestructive = false
    var organization = false

    var credentials: HarnessCredentialSet {
      HarnessCredentialSet(
        canPath: canPath,
        pin1Path: pin1Path,
        pin2Path: pin2Path,
        pukPath: pukPath
      )
    }

    var pinActionOptions: PinActionOptions {
      PinActionOptions(
        role: role,
        interface: interface,
        slotFilter: slotFilter,
        credentials: credentials,
        organization: organization
      )
    }
  }

  /// Parses CLI arguments (excluding argv[0]).
  public static func parse(_ arguments: [String]) throws -> Self {
    guard let verb = arguments.first else {
      return .help
    }
    if verb == "-h" || verb == "--help" || verb == "help" {
      return .help
    }
    if verb == "login" {
      return .login(try HarnessLogin(arguments: arguments.dropFirst()))
    }
    let flags = try parseFlags(Array(arguments.dropFirst()))
    return try buildCommand(verb: verb, flags: flags)
  }

  private static func buildCommand(verb: String, flags: ParsedFlags) throws -> Self {
    switch verb {
    case "readers":
      return .readers

    case "inspect":
      return .inspect(
        interface: flags.interface,
        slotFilter: flags.slotFilter,
        credentials: flags.credentials
      )

    case "certs":
      return .certs(
        interface: flags.interface,
        slotFilter: flags.slotFilter,
        credentials: flags.credentials
      )

    case "emrtd":
      return .emrtd(
        interface: flags.interface,
        slotFilter: flags.slotFilter,
        credentials: flags.credentials
      )

    case "unblock":
      return .unblock(flags.pinActionOptions)

    case "change":
      return .change(flags.pinActionOptions)

    case "verify":
      return .verify(
        role: flags.role,
        interface: flags.interface,
        slotFilter: flags.slotFilter,
        credentials: flags.credentials
      )

    case "matrix":
      return try buildMatrixCommand(flags: flags)

    default:
      throw HarnessError.invalidUsage("unknown subcommand '\(verb)'")
    }
  }

  private static func buildMatrixCommand(flags: ParsedFlags) throws -> Self {
    guard let profile = flags.cardProfile else {
      throw HarnessError.invalidUsage("matrix requires --card <profile>")
    }
    let resolved = HarnessCredentialSet.resolved(
      for: profile,
      directory: flags.credsDir,
      overrides: flags.credentials
    )
    return .matrix(
      MatrixOptions(
        profile: profile,
        interface: flags.interface,
        slotFilter: flags.slotFilter,
        credentials: resolved,
        allowDestructive: flags.allowDestructive
      )
    )
  }

  private static func parseFlags(_ tokens: [String]) throws -> ParsedFlags {
    var flags = ParsedFlags()
    var index = 0
    while index < tokens.count {
      let token = tokens[index]
      index += 1
      switch token {
      case "--allow-destructive":
        flags.allowDestructive = true

      case "--org":
        flags.organization = true

      default:
        let value = try nextValue(in: tokens, at: &index, forFlag: token)
        try applyValueFlag(token, value: value, into: &flags)
      }
    }
    return flags
  }

  private static func applyValueFlag(
    _ flag: String,
    value: String,
    into flags: inout ParsedFlags
  ) throws {
    if applyCredentialPathFlag(flag, value: value, into: &flags) {
      return
    }
    switch flag {
    case "--interface":
      guard let parsed = HarnessInterface(rawValue: value) else {
        throw HarnessError.invalidUsage("invalid --interface '\(value)' (expected contact or nfc)")
      }
      flags.interface = parsed

    case "--slot":
      flags.slotFilter = value

    case "--card":
      guard let parsed = HarnessCardProfile(rawValue: value) else {
        throw HarnessError.invalidUsage("unknown --card '\(value)'")
      }
      flags.cardProfile = parsed

    case "--role":
      flags.role = try parseRole(value)

    default:
      throw HarnessError.invalidUsage("unknown option '\(flag)'")
    }
  }

  private static func applyCredentialPathFlag(
    _ flag: String,
    value: String,
    into flags: inout ParsedFlags
  ) -> Bool {
    switch flag {
    case "--can-file":
      flags.canPath = value
      return true

    case "--pin1-file":
      flags.pin1Path = value
      return true

    case "--pin2-file":
      flags.pin2Path = value
      return true

    case "--puk-file":
      flags.pukPath = value
      return true

    case "--creds-dir":
      flags.credsDir = value
      return true

    default:
      return false
    }
  }

  private static func parseRole(_ value: String) throws -> CredentialRole {
    switch value {
    case "pin1":
      return .pin1

    case "pin2":
      return .pin2

    default:
      throw HarnessError.invalidUsage("invalid --role '\(value)' (expected pin1 or pin2)")
    }
  }

  private static func nextValue(
    in tokens: [String],
    at index: inout Int,
    forFlag flag: String
  ) throws -> String {
    guard index < tokens.count else {
      throw HarnessError.invalidUsage("missing value for \(flag)")
    }
    let value = tokens[index]
    index += 1
    return value
  }
}

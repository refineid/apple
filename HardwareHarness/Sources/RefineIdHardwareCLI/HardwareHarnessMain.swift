// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import HardwareHarnessLib

/// `@main` entry point for the `refineid-hw` developer hardware CLI.
@main
internal enum HardwareHarnessMain {
  internal static func main() async {
    do {
      let command = try HarnessCommand.parse(Array(CommandLine.arguments.dropFirst()))
      let exitCode = try await execute(command)
      exit(exitCode)
    } catch let error as HarnessError {
      writeStderr(error.description)
      exit(EXIT_FAILURE)
    } catch {
      writeStderr("Error: \(error)")
      exit(EXIT_FAILURE)
    }
  }

  private static func execute(_ command: HarnessCommand) async throws -> Int32 {
    switch command {
    case .help:
      print(HarnessCommand.usageText)
      return EXIT_SUCCESS

    case .login(let probe):
      return await probe.run() ? EXIT_SUCCESS : EXIT_FAILURE

    case .readers:
      let observations = try await LiveSlotOpener.collectObservations()
      print(HarnessReaderInventory.formatSummary(observations))
      return EXIT_SUCCESS

    case .inspect(let interface, let slotFilter, let credentials):
      let opener = try await LiveSlotOpener.select(interface: interface, slotFilter: slotFilter)
      return try runInspect(interface: interface, opener: opener, credentials: credentials)

    case .certs(let interface, let slotFilter, let credentials):
      let opener = try await LiveSlotOpener.select(interface: interface, slotFilter: slotFilter)
      return try runCerts(interface: interface, opener: opener, credentials: credentials)

    case .emrtd(let interface, let slotFilter, let credentials):
      return try await runEmrtd(
        interface: interface,
        slotFilter: slotFilter,
        credentials: credentials
      )

    case .unblock(let options):
      return try await runUnblock(options: options)

    case .change(let options):
      return try await runChange(options: options)

    case .verify(let role, let interface, let slotFilter, let credentials):
      let opener = try await LiveSlotOpener.select(interface: interface, slotFilter: slotFilter)
      return try runVerify(
        role: role,
        interface: interface,
        opener: opener,
        credentials: credentials
      )

    case .matrix(let options):
      return try await runMatrix(options: options)
    }
  }

  private static func runEmrtd(
    interface: HarnessInterface,
    slotFilter: String?,
    credentials: HarnessCredentialSet
  ) async throws -> Int32 {
    let opener = try await LiveSlotOpener.select(interface: interface, slotFilter: slotFilter)
    let (_, summary) = try opener.withSession(resetOnExit: true) { channel in
      try HarnessCardActions.readTravelDocumentContactless(
        over: channel,
        credentials: credentials
      )
    }
    print(summary.formattedLine())
    return EXIT_SUCCESS
  }

  private static func runMatrix(options: HarnessCommand.MatrixOptions) async throws -> Int32 {
    let opener = try await LiveSlotOpener.select(
      interface: options.interface,
      slotFilter: options.slotFilter
    )
    let results = HarnessMatrixRunner.run(
      profile: options.profile,
      interface: options.interface,
      opener: opener,
      credentials: options.credentials,
      allowDestructive: options.allowDestructive
    )
    let title = "\(options.profile.displayName) [\(options.interface.rawValue)]"
    print(HarnessStepResult.formatReport(title: title, results: results))
    return results.allSatisfy(\.passed) ? EXIT_SUCCESS : EXIT_FAILURE
  }

  private static func runInspect(
    interface: HarnessInterface,
    opener: LiveSlotOpener,
    credentials: HarnessCredentialSet
  ) throws -> Int32 {
    let summary = try opener.withSession(resetOnExit: interface == .nfc) { channel in
      switch interface {
      case .contact:
        try HarnessCardActions.inspectContact(
          over: channel,
          answerToReset: opener.answerToReset
        )

      case .nfc:
        try HarnessCardActions.inspectContactless(
          over: channel,
          credentials: credentials
        ).summary
      }
    }
    print(summary)
    return EXIT_SUCCESS
  }

  private static func runCerts(
    interface: HarnessInterface,
    opener: LiveSlotOpener,
    credentials: HarnessCredentialSet
  ) throws -> Int32 {
    let summary = try opener.withSession(resetOnExit: interface == .nfc) { channel in
      switch interface {
      case .contact:
        let certs = try HarnessCardActions.readCertificates(over: CardOperations(channel: channel))
        return certs.map { $0.formattedToken() }.joined(separator: ", ")

      case .nfc:
        return try HarnessCardActions.readContactlessCertsAndDocumentPresence(
          over: channel,
          credentials: credentials,
          includeEstonianDocumentNumber: false
        )
      }
    }
    print(summary)
    return EXIT_SUCCESS
  }

  private static func runUnblock(
    options: HarnessCommand.PinActionOptions
  ) async throws -> Int32 {
    let opener = try await LiveSlotOpener.select(
      interface: options.interface,
      slotFilter: options.slotFilter
    )
    let detail = try opener.withSession(resetOnExit: options.interface == .nfc) { channel in
      switch options.interface {
      case .contact:
        try HarnessCardActions.unblockContact(
          over: channel,
          role: options.role,
          credentials: options.credentials
        )

      case .nfc where options.organization:
        try HarnessCardActions.unblockOrganizationContactless(
          over: channel,
          role: options.role,
          credentials: options.credentials
        )

      case .nfc:
        try HarnessCardActions.unblockContactlessCan(
          over: channel,
          role: options.role,
          credentials: options.credentials
        )
      }
    }
    print(detail)
    return EXIT_SUCCESS
  }

  private static func runVerify(
    role: CredentialRole,
    interface: HarnessInterface,
    opener: LiveSlotOpener,
    credentials: HarnessCredentialSet
  ) throws -> Int32 {
    let detail = try opener.withSession(resetOnExit: interface == .nfc) { channel in
      switch interface {
      case .contact:
        try HarnessCardActions.verifyContactPin(
          over: channel,
          role: role,
          credentials: credentials
        )

      case .nfc:
        try HarnessCardActions.verifyContactlessCanPin(
          over: channel,
          role: role,
          credentials: credentials
        )
      }
    }
    print(detail)
    return EXIT_SUCCESS
  }

  private static func runChange(
    options: HarnessCommand.PinActionOptions
  ) async throws -> Int32 {
    let opener = try await LiveSlotOpener.select(
      interface: options.interface,
      slotFilter: options.slotFilter
    )
    if options.interface == .contact {
      let detail = try opener.withSession(resetOnExit: false) { channel in
        try HarnessCardActions.changeContactSelfRestoring(
          over: channel,
          role: options.role,
          credentials: options.credentials
        )
      }
      print(detail)
      return EXIT_SUCCESS
    }
    let result = HarnessMatrixRunner.runSelfRestoringContactlessChange(
      role: options.role,
      organization: options.organization,
      opener: opener,
      credentials: options.credentials
    )
    print(result.formattedLine())
    return result.passed ? EXIT_SUCCESS : EXIT_FAILURE
  }

  private static func writeStderr(_ message: String) {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import HardwareHarnessLib
import Testing

@Suite("HarnessCommand")
internal struct HarnessCommandTests {
  @Test("Parses matrix command and resolves default credential directory files")
  internal func parsesMatrixWithCredsDirectory() throws {
    let command = try HarnessCommand.parse([
      "matrix",
      "--card", "gemalto-s4-1-v3.1",
      "--interface", "nfc",
      "--slot", "PICC",
      "--creds-dir", "/var/empty/creds",
      "--allow-destructive",
    ])

    let expectedCreds = HarnessCredentialSet(
      canPath: "/var/empty/creds/fin-old-can.txt",
      pin1Path: "/var/empty/creds/fin-old-pin1.txt",
      pin2Path: "/var/empty/creds/fin-old-pin2.txt",
      pukPath: "/var/empty/creds/fin-old-puk.txt"
    )
    #expect(
      command
        == .matrix(
          HarnessCommand.MatrixOptions(
            profile: .gemaltoS41V31,
            interface: .nfc,
            slotFilter: "PICC",
            credentials: expectedCreds,
            allowDestructive: true
          )
        )
    )
  }

  @Test("Omits CAN path for organizational card profile")
  internal func omitsCanForOrganizationProfile() throws {
    let command = try HarnessCommand.parse([
      "matrix",
      "--card", "idemia-cosmo-x",
      "--interface", "nfc",
      "--creds-dir", "/var/empty/creds",
    ])

    let expectedOptions = HarnessCommand.MatrixOptions(
      profile: .idemiaCosmoX,
      interface: .nfc,
      slotFilter: nil,
      credentials: HarnessCredentialSet(
        canPath: nil,
        pin1Path: "/var/empty/creds/org-pin1.txt",
        pin2Path: "/var/empty/creds/org-pin2.txt",
        pukPath: "/var/empty/creds/org-puk.txt"
      ),
      allowDestructive: false
    )
    #expect(command == .matrix(expectedOptions))
  }

  @Test("Rejects unknown subcommands and missing required flags")
  internal func rejectsInvalidUsage() {
    #expect(throws: HarnessError.invalidUsage("unknown subcommand 'bogus'")) {
      _ = try HarnessCommand.parse(["bogus"])
    }
    #expect(throws: HarnessError.invalidUsage("matrix requires --card <profile>")) {
      _ = try HarnessCommand.parse(["matrix", "--interface", "contact"])
    }
  }
}

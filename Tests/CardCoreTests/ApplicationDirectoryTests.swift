// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

/// `EF.DIR` (`3F00/2F00`) parsing and `"Organisaatiokortti"` / `"Estonian eID"`
/// application label discovery.
@Suite
internal struct ApplicationDirectoryTests {
  private static let pkcs15Aid = WireHex.data("A000000063504B43532D3135")
  private static let otherAid = WireHex.data("A000000063504B43532D3939")

  private static func template(label: String, aid: Data, path: Data? = nil) -> Data {
    var body = DerEncoder.tlv(0x4F, aid)
    body.append(DerEncoder.tlv(0x50, Data(label.utf8)))
    if let path {
      body.append(DerEncoder.tlv(0x51, path))
    }
    return DerEncoder.tlv(0x61, body)
  }

  @Test
  internal func parsesOrganizationCardAndEstonianLabelsWithPadding() throws {
    let raw =
      Data([0x00, 0xFF])
      + Self.template(
        label: ApplicationDirectory.organizationCardLabel,
        aid: Self.pkcs15Aid,
        path: WireHex.data("3F005015")
      )
      + Data([0x00, 0x00, 0xFF])
    let directory = try #require(ApplicationDirectory(bytes: raw))

    #expect(directory.entries.count == 1)
    #expect(directory.indicatesOrganizationCard)
    #expect(
      directory.identifier(labelled: ApplicationDirectory.organizationCardLabel)
        == .identified(.fineidApplication)
    )
    #expect(directory.identifier(labelled: ApplicationDirectory.estonianEidLabel) == .absent)
  }

  @Test
  internal func rejectsIncompleteReadsAmbiguousLabelsBadAidAndOddPath() throws {
    let valid = Self.template(
      label: ApplicationDirectory.estonianEidLabel,
      aid: Self.pkcs15Aid
    )
    let incomplete = ConfirmedBinaryRead(bytes: valid, end: .incomplete)
    #expect(ApplicationDirectory(confirmedRead: incomplete) == nil)

    let confirmed = ConfirmedBinaryRead(bytes: valid, end: .confirmed)
    let parsed = try #require(ApplicationDirectory(confirmedRead: confirmed))
    #expect(!parsed.indicatesOrganizationCard)
    #expect(
      parsed.identifier(labelled: ApplicationDirectory.estonianEidLabel)
        == .identified(.fineidApplication)
    )

    let duplicate =
      valid
      + Self.template(label: ApplicationDirectory.estonianEidLabel, aid: Self.otherAid)
    let duplicateDirectory = try #require(ApplicationDirectory(bytes: duplicate))
    #expect(
      duplicateDirectory.identifier(labelled: ApplicationDirectory.estonianEidLabel) == .ambiguous
    )

    let shortAid = Self.template(label: "Bad", aid: Data([0x01, 0x02]))
    #expect(ApplicationDirectory(bytes: shortAid) == nil)

    let oddPath = Self.template(label: "Bad", aid: Self.pkcs15Aid, path: Data([0x50, 0x15, 0x01]))
    #expect(ApplicationDirectory(bytes: oddPath) == nil)
  }

  @Test
  internal func readApplicationDirectoryMemoizesOrganizationNumbering() throws {
    let efDir = Self.template(
      label: ApplicationDirectory.organizationCardLabel,
      aid: Self.pkcs15Aid
    )
    let efDirHex = efDir.map { String(format: "%02X", $0) }.joined()
    let offsetHex = String(format: "%04X", efDir.count)

    let channel = ScriptedChannel([
      ("00A4000C023F00", "9000"),
      ("00A4020C022F00", "9000"),
      ("00B0000080", efDirHex + "9000"),
      ("00B0\(offsetHex)01", "6282"),
      ("00B0\(offsetHex)00", "6282"),
    ])
    let operations = CardOperations(channel: channel)

    let directory = try operations.readApplicationDirectory()
    #expect(directory.indicatesOrganizationCard)
    #expect(operations.resolvedNumbering == .organization)
    #expect(channel.isExhausted)
  }
}

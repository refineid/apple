// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Testing

@testable import CardCore

internal struct PersonalCardAccessNumberTests {
  @Test
  internal func unresolvedAndOrganizationCardsNeverQualify() {
    for probe: RetryProbeOutcome? in [nil, .noInformation, .other(0x6A88)] {
      #expect(!PersonalCardAccessNumber.permits(numbering: .citizen, probe: probe))
      #expect(!PersonalCardAccessNumber.permits(numbering: .estonian2025, probe: probe))
    }
    #expect(!PersonalCardAccessNumber.permits(numbering: nil, probe: .locked))
    #expect(!PersonalCardAccessNumber.permits(numbering: .organization, probe: .locked))
  }

  @Test
  internal func identifiedPersonalFamiliesQualify() {
    #expect(PersonalCardAccessNumber.permits(numbering: .citizen, probe: .locked))
    #expect(PersonalCardAccessNumber.permits(numbering: .estonian2025, probe: .invalidated))
    #expect(PersonalCardAccessNumber.permits(numbering: .estonian2018, probe: nil))
  }

  @Test
  internal func accountBindsTheFullChip() throws {
    let first = try #require(ChipSerial(value: "first-AA0000001"))
    let second = try #require(ChipSerial(value: "second-AA0000001"))
    let key = CardCanOffer.libraryAccount(chip: first)
    #expect(key != CardCanOffer.libraryAccount(chip: second))
    #expect(!key.contains(first.value))
    let number = try #require(CardAccessNumber(digits: "012345"))
    #expect(Mirror(reflecting: number).children.isEmpty)
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

/// Mute/unseated card diagnostics (`SCARD_STATE_MUTE` / empty ATR) surfaced
/// distinctly from empty readers and responsive cards.
@Suite
internal struct ReaderSlotDiagnosisTests {
  @Test
  internal func emptyAndMissingSlotsReportNoReadersOrNoCard() {
    #expect(ReaderSlotDiagnosis.diagnose([]) == .noReaders)
    #expect(
      ReaderSlotDiagnosis.diagnose([
        ReaderSlotObservation(name: "ACS ACR39U", state: .empty, answerToReset: nil)
      ]) == .noCardPresent
    )
  }

  @Test
  internal func muteOnlyReadersSurfaceCardMute() {
    let muteState = ReaderSlotDiagnosis.diagnose([
      ReaderSlotObservation(name: "ACS ACR39U ICC Reader", state: .muteCard, answerToReset: nil)
    ])
    #expect(muteState == .cardMute(readers: ["ACS ACR39U ICC Reader"]))

    let emptyAtr = ReaderSlotDiagnosis.diagnose([
      ReaderSlotObservation(name: "ACS ACR39U ICC Reader", state: .validCard, answerToReset: Data())
    ])
    #expect(emptyAtr == .cardMute(readers: ["ACS ACR39U ICC Reader"]))
  }

  @Test
  internal func interfaceUsesReportedATR() {
    let direct = WireHex.data("3B00")
    let synthesized = WireHex.data("3B80800101")
    let absent = ReaderSlotObservation(name: "Reader", state: .probing, answerToReset: nil)
    let contact = ReaderSlotObservation(
      name: "Reader", state: .validCard, answerToReset: direct)
    let contactless = ReaderSlotObservation(
      name: "Reader", state: .validCard, answerToReset: synthesized)
    #expect(absent.interface == nil)
    #expect(contact.interface == .contact)
    #expect(contactless.interface == .contactless)
    #expect(contactless.cardModel == nil)
  }

  @Test
  internal func mixedMuteAndResponsiveReadersReturnOnlyResponsive() {
    let prefixOnly = WireHex.data("3B8F8001")
    let responsive = ReaderSlotObservation(
      name: "ACS ACR1581 1S Dual Reader PICC",
      state: .validCard,
      answerToReset: prefixOnly
    )
    let mute = ReaderSlotObservation(
      name: "ACS ACR1581 1S Dual Reader ICC",
      state: .muteCard,
      answerToReset: nil
    )
    #expect(ReaderSlotDiagnosis.diagnose([mute, responsive]) == .responsive(readers: [responsive]))
  }
}

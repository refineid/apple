// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Classifies the current set of smart-card reader slots so mute/unseated
/// cards (`SCARD_STATE_MUTE` / empty ATR) are surfaced distinctly from
/// responsive non-FINEID tokens or empty readers.
public enum ReaderSlotDiagnosis: Equatable, Sendable {
  /// Every card-present reader reported a mute/unseated card (failed to answer
  /// reset, e.g. wrong orientation, dirty pads, or unresponsive chip).
  case cardMute(readers: [String])

  /// Readers are attached, but none currently hold a card.
  case noCardPresent

  /// No smart-card readers are attached.
  case noReaders

  /// At least one reader holds a responsive (non-mute) card.
  case responsive(readers: [ReaderSlotObservation])

  /// Classifies reader slot observations, surfacing mute cards distinctly.
  ///
  /// Mirrors `refineid-card-ops` and `refineid-pcsc` reader-pick diagnosis.
  public static func diagnose(_ observations: [ReaderSlotObservation]) -> Self {
    guard !observations.isEmpty else {
      return .noReaders
    }
    let present = observations.filter(\.isCardPresent)
    guard !present.isEmpty else {
      return .noCardPresent
    }
    let responsive = present.filter { !$0.isCardMute }
    if responsive.isEmpty {
      return .cardMute(readers: present.map(\.name))
    }
    return .responsive(readers: responsive)
  }
}

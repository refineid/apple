// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

#if canImport(CryptoTokenKit)
  import CryptoTokenKit
#endif

/// One smart-card reader slot's observed presence and ATR state, decoupled
/// from CryptoTokenKit so mute-card classification is pure and unit-testable.
public struct ReaderSlotObservation: Equatable, Sendable {
  /// Observed slot presence state, mirroring `TKSmartCardSlot.State` and
  /// PC/SC `SCARD_STATE_*` flags.
  public enum State: Equatable, Sendable {
    /// Reader is attached with no card inserted.
    case empty
    /// Reader slot is no longer present.
    case missing
    /// A card is physically seated but failed to answer power-up/ATR reset (`SCARD_STATE_MUTE`).
    case muteCard
    /// Reader is probing a newly inserted card.
    case probing
    /// A card answered reset and is ready for sessions.
    case validCard
  }

  /// Interface indicated by the reader's ATR.
  public enum Interface: Equatable, Sendable {
    case contact
    case contactless
  }

  /// System reader slot name.
  public let name: String

  /// Observed slot state.
  public let state: State

  /// Answer-to-Reset bytes reported by the slot, if any.
  public let answerToReset: Data?

  /// The interface inferred from ATR framing, if the reader reported an ATR.
  public var interface: Interface? {
    guard let answerToReset else { return nil }
    return AnswerToReset.indicatesContactlessInterface(bytes: answerToReset)
      ? .contactless : .contact
  }

  /// The FINEID model recognized from the reported ATR, if known.
  public var cardModel: FineidCardModel? {
    answerToReset.flatMap(AnswerToReset.init(bytes:))
      .flatMap(FineidCardModel.classify(answerToReset:))
  }

  /// Whether a card is physically seated in this slot.
  public var isCardPresent: Bool {
    switch state {
    case .muteCard, .probing, .validCard:
      true

    case .empty, .missing:
      false
    }
  }

  /// Whether the seated card failed to answer reset (`SCARD_STATE_MUTE` or
  /// an empty ATR on a present slot).
  public var isCardMute: Bool {
    switch state {
    case .muteCard:
      true

    case .validCard:
      answerToReset?.isEmpty ?? true

    case .empty, .missing, .probing:
      false
    }
  }

  /// Creates one reader slot observation.
  public init(name: String, state: State, answerToReset: Data?) {
    self.name = name
    self.state = state
    self.answerToReset = answerToReset
  }

  #if canImport(CryptoTokenKit)
    /// Captures an observation from a live `TKSmartCardSlot`.
    public init(name: String, slot: TKSmartCardSlot) {
      let mapped: State
      switch slot.state {
      case .empty:
        mapped = .empty

      case .missing:
        mapped = .missing

      case .muteCard:
        mapped = .muteCard

      case .probing:
        mapped = .probing

      case .validCard:
        mapped = .validCard

      @unknown default:
        mapped = .empty
      }
      self.init(name: name, state: mapped, answerToReset: slot.atr?.bytes)
    }
  #endif
}

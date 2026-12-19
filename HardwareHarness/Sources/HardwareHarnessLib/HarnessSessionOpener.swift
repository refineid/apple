// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Abstracts opening exclusive card sessions and performing post-session
/// contactless resets so matrix workflows run identically over live
/// CryptoTokenKit slots and mock unit-test channels.
public protocol HarnessSessionOpener: Sendable {
  /// Answer-to-Reset bytes reported by the selected slot, if available.
  var answerToReset: Data? { get }

  /// Runs `body` inside one exclusive card session; when `resetOnExit` is
  /// true (used for contactless slots), resets the card after the session ends.
  func withSession<Value>(
    resetOnExit: Bool,
    _ body: (any CardChannel) throws -> Value
  ) throws -> Value

  /// Runs `body` inside an exclusive session restricted to ISO/IEC 7816 T=0
  /// to exercise T=0 protocol fallback on contact cards.
  func withForcedT0Session<Value>(
    _ body: (any CardChannel) throws -> Value
  ) throws -> Value
}

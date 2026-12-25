// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Setup state of a document as seen through one source.
public enum DocumentLifecycle: Equatable, Sendable {
  /// A local activation step remains.
  case awaitingActivation
  /// A personal document needs its access number.
  case awaitingCan(refused: Bool)
  /// An organization card must first be read through the contact interface.
  case awaitingCardSlot
  /// No setup step remains. Each operation still needs a readiness check.
  case ready
  /// Hardware is present but no live publication has established setup.
  case unresolved
}

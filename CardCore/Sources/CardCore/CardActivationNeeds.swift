// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Which PINs still await activation (FINEID S4-1 §4.6).
public struct CardActivationNeeds: Equatable, Sendable {
  /// Whether PIN1 still awaits its first holder value.
  public let pin1: Bool

  /// Whether PIN2 still awaits its first holder value.
  public let pin2: Bool

  /// Whether the card still has any activation work left.
  public var any: Bool { pin1 || pin2 }

  /// Records the independent state of both PINs.
  public init(pin1: Bool, pin2: Bool) {
    self.pin1 = pin1
    self.pin2 = pin2
  }
}

extension CardOperations {
  /// Use the same evidence for the activation form and certificate publication.
  ///
  /// An inconclusive read cannot establish that either PIN was already set.
  /// EstEID has no activation step. Its first-use PIN 2 rule is signing-only.
  public func activationNeeds(for classification: ActivationClassification) throws
    -> CardActivationNeeds?
  {
    try activationNeeds(for: classification, setupChanges: [:])
  }

  /// Only the first publication check may consume the setup observations.
  internal func activationNeeds(
    for classification: ActivationClassification,
    setupChanges: [CredentialRole: PinChangeRecord]
  ) throws -> CardActivationNeeds? {
    guard let scheme = classification.scheme else {
      return CardActivationNeeds(pin1: false, pin2: false)
    }
    let first = try publicationState(
      for: .pin1, scheme: scheme, setupRecord: setupChanges[.pin1])
    guard first != .undecided else { return nil }
    let second = try publicationState(
      for: .pin2, scheme: scheme, setupRecord: setupChanges[.pin2])
    guard second != .undecided else { return nil }
    return CardActivationNeeds(pin1: first == .ready, pin2: second == .ready)
  }
}

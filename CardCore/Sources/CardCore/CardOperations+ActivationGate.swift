// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Authorizes an operation from this session's counter-safe observations.
extension CardOperations {
  /// The older scheme ships with blocked PINs (FINEID S4-1 section 4.6.1).
  internal static func requireIssuedPin(_ probe: RetryProbeOutcome) throws {
    switch probe {
    case .verified:
      return

    case .remaining(let count):
      guard count.attemptsRemaining <= RetryCount.pristineAllowance else {
        throw ActivationGateError.unconfirmed
      }
      if count.isBlocked { throw ActivationGateError.activationRequired }

    case .invalidated, .locked:
      throw ActivationGateError.activationRequired

    case .noInformation, .other:
      throw ActivationGateError.unconfirmed
    }
  }

  /// Requires complete FINEID activation even for an already verified key.
  ///
  /// Both changed flags are sufficient for either FINEID issuance scheme.
  /// Only the older blocked-at-issuance scheme permits a counter fallback.
  /// EstEID first-use PIN changes have their own rules.
  internal func requireActivatedCard() throws {
    try requireActivatedCard(recovery: nil)
  }

  private func requireActivatedCard(recovery: CredentialRole?) throws {
    let numbering = try resolveCredentialReferences()
    guard !numbering.isEstonian, referenceMemo.activatedNumbering != numbering else { return }
    if numbering == .organization, channelPin != nil {
      // Organization PACE checks the password states before opening the channel.
      guard channelPin != .puk, !referenceMemo.checkedPublication else {
        throw ActivationGateError.unconfirmed
      }
      return
    }
    if case .other = probedRetryCounter(role: .pin1) { throw ActivationGateError.unconfirmed }
    try checkBothPins(recovery: recovery)
    if recovery == nil { referenceMemo.activatedNumbering = numbering }
  }

  private func checkBothPins(recovery: CredentialRole?) throws {
    var scheme: ActivationScheme?
    for role in [CredentialRole.pin1, .pin2] {
      switch try checkedChangeRecord(role: role) {
      case .changed:
        continue

      case .unchanged:
        throw ActivationGateError.activationRequired

      case .unreadable:
        if scheme == nil { scheme = activationClassification()?.scheme }
        guard scheme == .activationCodeIsPuk else { throw ActivationGateError.unconfirmed }
        // On these cards a PUK reset is also how activation sets the PIN.
        // A blocked status alone cannot distinguish the two operations.
        if let recovery, try probeRetryCounter(role: recovery).requiresReset { continue }
        let probe = try probeRetryCounter(role: role)
        try Self.requireIssuedPin(probe)
      }
    }
  }

  /// Recheck the target PIN before each activation write.
  ///
  /// A partly completed activation cannot authorize a different command.
  internal func requirePinUpdate(
    _ purpose: PinUpdatePurpose,
    role: CredentialRole,
    numbering: CredentialReferenceSet,
    scheme: ActivationScheme
  ) throws {
    guard try resolveCredentialReferences() == numbering else {
      throw ActivationGateError.unconfirmed
    }
    if channelPin == .puk {
      guard numbering == .organization, scheme == .activationCodeIsPuk,
        channelReset?.permits(role, purpose: purpose) == true,
        referenceMemo.spentResetTargets.insert(role).inserted
      else { throw ActivationGateError.unconfirmed }
      return
    }
    if purpose == .maintenance {
      try requireActivatedCard(recovery: scheme == .activationCodeIsPuk ? role : nil)
      return
    }
    guard !numbering.isEstonian else { throw ActivationGateError.unconfirmed }
    try requireActivationTarget(role, scheme: scheme)
  }

  private func requireActivationTarget(
    _ role: CredentialRole,
    scheme: ActivationScheme
  ) throws {
    let presenting: CredentialRole = scheme == .presetActivationPin ? role : .puk
    let probe = try probeRetryCounter(role: presenting)
    if presenting != .puk, probe.requiresReset { throw CardOperationError.pinBlocked }
    guard RetryFloor.evaluate(probeOutcome: probe, presenting: presenting) == .proceed,
      activationClassification()?.scheme == scheme
    else {
      throw ActivationGateError.unconfirmed
    }
    switch try publicationState(for: role, scheme: scheme, setupRecord: nil) {
    case .ready:
      return

    case .alreadyActivated:
      throw ActivationGateError.alreadyActivated

    case .undecided:
      throw ActivationGateError.unconfirmed
    }
  }

  internal func checkedChangeRecord(role: CredentialRole) throws -> PinChangeRecord {
    let (record, status) = try pinChangeProbe(role: role)
    switch status {
    case .securityNotSatisfied, .smDataObjectsIncorrect, .staleSecureChannel:
      throw ActivationGateError.unconfirmed

    default:
      return record
    }
  }
}

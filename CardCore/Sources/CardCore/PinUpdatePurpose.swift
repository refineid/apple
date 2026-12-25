// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Separates issuance-letter activation from an ordinary change or recovery.
public enum PinUpdatePurpose: Equatable, Sendable {
  /// Only the activation flow may set an as-yet unchanged PIN.
  case activation

  /// Requires completed activation on a FINEID card.
  case maintenance

  /// Do not let an ordinary PIN enter the issuance path by mistake.
  internal func checkEntry(
    _ role: CredentialRole, count: Int, scheme: ActivationScheme
  ) throws {
    if self == .activation, count != scheme.activationEntryDigitCount {
      throw CardOperationError.pinLengthRefused(role)
    }
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The activation check stopped an operation before it could use a credential.
public enum ActivationGateError: Error, Equatable, Sendable {
  /// At least one PIN still has its factory value.
  case activationRequired

  /// This PIN has already been set. Never try the issuance code again.
  case alreadyActivated

  /// The current insertion did not confirm the requested operation.
  case unconfirmed
}

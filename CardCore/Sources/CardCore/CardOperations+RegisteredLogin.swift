// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension CardOperations {
  /// Match the exact personal card selected for a Web eID login (RAPP section 9.2).
  ///
  /// The registered certificate still needs live publication and PIN checks.
  /// A different or incomplete serial is terminal. A channel without a fresh
  /// CAN opening uses its own live certificate, never another registration.
  public func authenticationLeaf(for registration: PrimeStore.Registration) throws -> Data {
    guard channelPin == nil, let secure = channel as? SecureMessagingChannel, !secure.failed,
      registration.isCurrent
    else { throw CardOperationError.tokenInfoMalformed }
    if secure.freshCanSelection, registration.numbering == .citizen,
      let serial = registration.loginSerial
    {
      try confirmRegisteredSerial(serial)
    } else {
      guard try sessionCertificate(.authentication) == registration.certificate,
        try resolveCredentialReferences() == registration.numbering
      else { throw CardOperationError.tokenInfoMalformed }
    }
    guard registration.isCurrent else { throw CardOperationError.tokenInfoMalformed }
    return registration.certificate
  }

  /// Match the current personal registration.
  ///
  /// A match alone cannot establish publication or credential readiness.
  public func recognizeRegisteredCard(_ registration: PrimeStore.Registration) throws {
    guard registration.numbering == .citizen, let serial = registration.loginSerial,
      registration.isCurrent
    else { throw CardOperationError.tokenInfoMalformed }
    try matchRegisteredSerial(serial)
    guard registration.isCurrent else { throw CardOperationError.tokenInfoMalformed }
  }

  /// Login additionally requires live evidence of the credential profile.
  internal func confirmRegisteredSerial(_ serial: TokenInfoFile.SerialField) throws {
    try matchRegisteredSerial(serial)
    guard try resolveCredentialReferences() == .citizen,
      PersonalCardAccessNumber.permits(
        numbering: resolvedNumbering, probe: probedRetryCounter(role: .pin1))
    else { throw CardOperationError.tokenInfoMalformed }
  }

  /// One protected selection and one bounded read with no retry.
  internal func matchRegisteredSerial(_ serial: TokenInfoFile.SerialField) throws {
    guard let secure = channel as? SecureMessagingChannel, secure.freshCanSelection,
      canReadSelectedApplication, try readSerialWindow() == serial
    else { throw CardOperationError.tokenInfoMalformed }
  }

  /// Compare a second, timed read on the development probe's channel.
  ///
  /// Xcode can run the probe with an optimized CardCore. Require the
  /// observer on the actual transport regardless of package build flags.
  /// This comparison cannot create a registration or authorize a login.
  public func measureTokenInfoSerial(against expected: ChipSerial) throws -> Bool {
    guard let secure = channel as? SecureMessagingChannel, secure.readObserver != nil,
      canReadSelectedApplication
    else { throw CardOperationError.tokenInfoMalformed }
    return try readSerialWindow().chip == expected
  }

  private func readSerialWindow() throws -> TokenInfoFile.SerialField {
    guard let start = ReadOffset(value: .zero),
      let length = ExpectedResponseLength(count: TokenInfoFile.serialWindow),
      try transmit(.selectElementaryFile(.tokenInfo)).statusWord == .success
    else { throw CardOperationError.tokenInfoMalformed }
    let reply = try transmit(.readBinary(offset: start, expectedLength: length))
    guard let field = TokenInfoFile.SerialField(reply: reply)
    else { throw CardOperationError.tokenInfoMalformed }
    return field
  }
}

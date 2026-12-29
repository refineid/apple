// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappOperationDriver {
    /// Requests one SCS signature with its evidence and exact key binding.
    public func beginScsSign(
      binding: RappScsBinding,
      keyProfile: KeyProfile,
      algorithm: SignatureAlgorithm,
      digest: Data,
      expiresAfterMilliseconds: UInt64
    ) throws -> [Command] {
      try beginScsSign(
        identifier: entropy.operationID(),
        request: RappScsRequest(
          binding: binding, keyProfile: keyProfile.binding,
          algorithm: algorithm.binding, digest: digest),
        expiresAfterMilliseconds: expiresAfterMilliseconds)
    }

    internal func beginScsSign(
      identifier: RappOperationIdentifier,
      request: RappScsRequest,
      expiresAfterMilliseconds: UInt64
    ) throws -> [Command] {
      try Task.checkCancellation()
      return try commands(
        bridge.beginScsSign(
          operationId: identifier, request: request, localStartMs: clock.monotonicMilliseconds(),
          expiresAfterMs: expiresAfterMilliseconds))
    }

    fileprivate func scsAgreementDeadline(_ identifier: RappOperationIdentifier) throws -> UInt64 {
      try bridge.scsAgreementDeadline(operationId: identifier)
    }

    fileprivate func scsDeadline(_ identifier: RappOperationIdentifier) throws -> UInt64 {
      try bridge.scsDeadline(operationId: identifier)
    }

    fileprivate func expireUnstartedScs(_ identifier: RappOperationIdentifier) throws -> [Command] {
      try commands(
        bridge.expireUnstartedScs(operationId: identifier, nowMs: clock.monotonicMilliseconds()))
    }
  }

  extension RappConnectionCoordinator {
    /// Requests one SCS signature.
    ///
    /// The completed begin's operation ID names its agreement.
    public func beginScsSign(
      binding: RappScsBinding,
      keyProfile: RappOperationDriver.KeyProfile,
      algorithm: RappOperationDriver.SignatureAlgorithm,
      digest: Data,
      expiresAfterMilliseconds: UInt64
    ) async throws {
      let driver = try operationDriver()
      await handleOperation(
        try await driver.beginScsSign(
          binding: binding, keyProfile: keyProfile, algorithm: algorithm, digest: digest,
          expiresAfterMilliseconds: expiresAfterMilliseconds))
    }

    /// The live begin's agreement deadline on the continuous clock in milliseconds.
    public func scsAgreementDeadline(operationID: RappOperationIdentifier) async throws -> UInt64 {
      try await operationDriver().scsAgreementDeadline(operationID)
    }

    /// The approved SCS operation's original continuous-clock deadline in milliseconds.
    public func scsDeadline(operationID: RappOperationIdentifier) async throws -> UInt64 {
      try await operationDriver().scsDeadline(operationID)
    }

    /// Report expiry before any credential command started.
    public func expireUnstartedScs(operationID: RappOperationIdentifier) async throws {
      let driver = try operationDriver()
      await handleOperation(try await driver.expireUnstartedScs(operationID))
      answered(operationID)
    }
  }
#endif

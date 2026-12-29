// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import RappEngine

  extension RappConnectionCoordinator {
    /// The approved login's original continuous-clock deadline in milliseconds.
    public func loginDeadline(operationID: RappOperationIdentifier) async throws -> UInt64 {
      try await operationDriver().loginDeadline(operationID)
    }

    /// Expire a login blocked before a credential command could begin.
    public func expireUnstartedLogin(operationID: RappOperationIdentifier) async throws {
      let driver = try operationDriver()
      await handleOperation(try await driver.expireUnstartedLogin(operationID))
      answered(operationID)
    }
  }

  extension RappOperationDriver {
    fileprivate func loginDeadline(_ identifier: RappOperationIdentifier) throws -> UInt64 {
      try bridge.loginDeadline(operationId: identifier)
    }

    fileprivate func expireUnstartedLogin(_ identifier: RappOperationIdentifier) throws -> [Command]
    {
      try commands(
        bridge.expireUnstartedLogin(
          operationId: identifier, nowMs: clock.monotonicMilliseconds()))
    }
  }
#endif

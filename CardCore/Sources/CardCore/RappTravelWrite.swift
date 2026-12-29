// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation

  /// A disclosure frame with its original deadline intact.
  internal struct RappTravelWrite: Sendable {
    @TaskLocal internal static var pending: Self?

    internal let deadline: UInt64
    internal let current: @MainActor @Sendable () -> Bool

    /// A sealed frame cannot be dropped while keeping the channel open.
    internal static func wait(
      for write: Task<Void, any Error>, travel: Self?, owner: RappConnectionCoordinator
    ) async throws {
      guard let limit = travel?.deadline else {
        try await write.value
        return
      }
      let timeout = Task {
        let now = RappPlatformClock().monotonicMilliseconds()
        if now <= limit {
          try await Task.sleep(for: .milliseconds(limit - now + 1))
        }
        try Task.checkCancellation()
        write.cancel()
        await owner.finish(.transportFailure)
      }
      defer { timeout.cancel() }
      try await withTaskCancellationHandler {
        try await write.value
      } onCancel: {
        write.cancel()
        Task { await owner.finish(.transportFailure) }
      }
    }

    @MainActor
    internal func validate() throws {
      guard current(), !Task.isCancelled,
        RappPlatformClock().monotonicMilliseconds() <= deadline
      else { throw CancellationError() }
    }

    @MainActor
    internal func commit(_ delivered: (@MainActor @Sendable () -> Void)?) throws {
      try validate()
      delivered?()
    }
  }
#endif

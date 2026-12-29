// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import Foundation

  /// The lock-screen notice of one credential action waiting for the unlock.
  internal struct RappUnlockWait: Sendable, Equatable {
    /// The prompt identifier of the operation that waits.
    internal let requestID: String
    /// The computer that asks.
    internal let requester: String
    /// Only the role is needed on the lock screen.
    internal let requiresPin2: Bool

    /// The sentence naming the computer and the PIN (RAPP v26.12.29 §8.2
    /// item 3); documents stay off the lock screen.
    internal var message: String {
      requiresPin2
        ? RappAuthorizationPrompt.unlockSignatureMessage(computer: requester)
        : RappAuthorizationPrompt.unlockAuthenticationMessage(computer: requester)
    }

    internal init(requestID: String, requester: String, requiresPin2: Bool) {
      self.requestID = requestID
      self.requester = requester
      self.requiresPin2 = requiresPin2
    }

    internal init(requestID: String, requester: String, action: RappAuthorizationRequest.Action) {
      self.init(requestID: requestID, requester: requester, requiresPin2: action.requiresPin2)
    }
  }
#endif

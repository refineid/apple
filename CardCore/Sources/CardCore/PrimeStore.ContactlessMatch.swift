// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension PrimeStore {
  /// A contactless lookup result and the field purpose it represents.
  public struct ContactlessMatch: Sendable {
    /// The identity metadata to publish.
    public let identity: PrimedIdentity

    /// True only for the app's one-time registration field.
    ///
    /// The token extension must publish without taking a card session in
    /// this field. Later signing fields take and retain the session.
    public let isRegistrationField: Bool

    /// Creates a contactless match pairing an identity with its field mark.
    public init(identity: PrimedIdentity, isRegistrationField: Bool) {
      self.identity = identity
      self.isRegistrationField = isRegistrationField
    }

    /// A pending browser operation may retain only a system-owned signing field.
    public static func permitsSigningHold(
      isRegistrationField: Bool, pending: Bool, hasAcceptedPin: Bool
    ) -> Bool {
      !isRegistrationField && (pending || hasAcceptedPin)
    }
  }
}

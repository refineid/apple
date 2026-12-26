// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import XCTest

  /// The virtual card journeys every GUI test in this bundle drives.
  internal enum VirtualIDCardUITestSupport {
    internal enum Destination {
      case activation
      case readerIdentity
      case registeredIdentity
      case setupActions
    }

    internal enum SigningOffer {
      case changePIN2
      case ready
    }

    internal struct CredentialJourney {
      internal let task: String
      internal let fields: [(identifier: String, value: String)]
      internal let action: String
      internal let outcome: String
    }
  }

#endif

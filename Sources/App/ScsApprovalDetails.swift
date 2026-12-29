// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Foundation

  /// An immutable view of one SCS operation validated on the phone.
  internal struct ScsApprovalDetails: Equatable, Sendable {
    internal enum Action: Equatable, Sendable {
      case challenge
      case cms
      case document
      case handshake(ScsSignPurpose)
    }

    internal let action: Action
    internal let origin: String
    internal let certificate: String
    internal let algorithm: String
    internal let digest: String

    internal var purpose: ScsSignPurpose {
      switch action {
      case .challenge:
        .authentication
      case .cms, .document:
        .qualified
      case .handshake(let role):
        role
      }
    }

    internal var title: String {
      switch action {
      case .challenge:
        String(localized: "Authenticate with SCS")
      case .cms:
        String(localized: "Create a detached CMS signature")
      case .document:
        String(localized: "Sign document with SCS")
      case .handshake:
        String(localized: "Sign SCS handshake")
      }
    }

    internal func message(requester: String) -> String {
      var lines = [
        String(localized: "Reported origin from \(requester)"),
        origin,
        purpose == .qualified
          ? String(localized: "Qualified signing certificate (SHA-256)")
          : String(localized: "Authentication certificate (SHA-256)"),
        certificate,
      ]
      switch action {
      case .handshake:
        lines.append(String(localized: "This approves only the handshake."))
        lines.append(String(localized: "Handshake digest (\(algorithm))"))
      case .challenge:
        lines.append(String(localized: "Challenge digest (\(algorithm))"))
      case .cms, .document:
        lines.append(String(localized: "Document digest (\(algorithm))"))
      }
      lines.append(digest)
      return lines.joined(separator: "\n")
    }
  }
#endif

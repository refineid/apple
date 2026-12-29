// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Foundation

  /// One authenticated RAPP request awaiting the card holder's decision.
  ///
  /// SwiftUI receives only the holder-facing evidence. No credentials,
  /// agreement material, keys or wire frames belong in the prompt.
  internal struct RappAuthorizationRequest: Sendable, Equatable {
    internal enum Action: Sendable, Equatable {
      case browserAuthentication
      case documentSignature
      case scs(ScsApprovalDetails)
      case webEidAuthentication(origin: WebEidOrigin)

      internal var requiresPin2: Bool {
        switch self {
        case .browserAuthentication, .webEidAuthentication:
          false
        case .documentSignature:
          true
        case .scs(let evidence):
          evidence.purpose == .qualified
        }
      }
    }

    internal let requestID: String
    internal let requester: String
    internal let action: Action
    /// The documents a signature names, in signing order; empty for an
    /// authentication.
    internal let documentNames: [String]
    /// The files a package holds, in container order, shown under its
    /// name; empty for anything but a package (RAPP v26.12.29 §9.3).
    internal var containedFiles: [String] = []
    /// What the card said about the PIN the holder entered last for this
    /// request, when it refused it (RAPP v26.12.29 §10.2).
    internal let notice: String?

    /// The prompt's title, naming the act.
    internal var title: String {
      switch action {
      case .browserAuthentication, .webEidAuthentication:
        RappAuthorizationPrompt.authenticationTitle

      case .documentSignature:
        RappAuthorizationPrompt.signatureTitle

      case .scs(let evidence):
        evidence.title
      }
    }

    /// The prompt's one sentence, naming the computer and the documents.
    internal var message: String {
      switch action {
      case .browserAuthentication:
        RappAuthorizationPrompt.authenticationMessage(computer: requester)

      case .webEidAuthentication(let origin):
        RappAuthorizationPrompt.authenticationMessage(computer: requester) + "\n" + origin.value

      case .scs(let evidence):
        evidence.message(requester: requester)

      case .documentSignature:
        if let package = documentNames.first, documentNames.count == 1, !containedFiles.isEmpty {
          RappAuthorizationPrompt.packageMessage(
            computer: requester, package: package, files: containedFiles)
        } else {
          RappAuthorizationPrompt.signatureMessage(computer: requester, documents: documentNames)
        }
      }
    }

    /// Origin, card and document evidence belong on the unlocked phone.
    internal var notificationMessage: String {
      if case .scs = action {
        return String(localized: "\(requester) requests your approval. Open RefineID to review.")
      }
      return message
    }
  }
#endif

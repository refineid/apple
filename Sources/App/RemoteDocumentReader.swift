// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// The authentication leaf offered by a paired phone over a held session.
  ///
  /// A session can confirm the same offer again during departure grace. Its
  /// fingerprint alone identifies neither the pairing nor a signing credential.
  internal struct RemoteDocumentReader: Sendable {
    private let reader = RemoteReaderID()
    private let document = DocumentID()
    internal let pairing: PersistentTokenPairing
    private let inventory: DocumentCertificates
    private let holder: String?
    private var availability = DocumentSource.RemoteAvailability.retained

    internal init?(pairing: PersistentTokenPairing, authentication: CertBundle) {
      guard let leaves = DocumentCertificates(auth: authentication, signing: []) else {
        return nil
      }
      self.pairing = pairing
      inventory = leaves
      holder = DistinguishedName.holderLine(fromCertificate: authentication.leafDER)
    }

    internal func matches(pairing: PersistentTokenPairing, authentication: CertBundle) -> Bool {
      self.pairing == pairing && inventory.auth == authentication
    }

    internal mutating func confirm(
      session: PersistentTokenPairing, fingerprint: RappCertificateFingerprint, at date: Date
    ) -> Bool {
      guard session == pairing, let auth = inventory.auth, auth.isCurrent(at: date),
        RappCertificateFingerprint(certificate: auth.leafDER) == fingerprint
      else {
        retain()
        return false
      }
      availability = .confirmed(authentication: true, signing: false)
      return true
    }

    #if os(iOS)
      /// Only the selected login can dispatch on this live reader.
      @MainActor
      internal func requestAuthentication(
        _ login: RemoteWebEidLogin,
        request: WebEidBridgeRequest,
        shouldContinue: @Sendable () -> Bool
      ) async -> Result<WebEidResponsePayload, WebEidCardFailure> {
        guard shouldContinue(), RemoteWebEidLogin.current(for: request.command) == login,
          let session = PersistentTokenRegistry.shared.holderSession,
          session.pairID == pairing.pairID,
          RemoteWebEidLogin(reader: self, binding: login.binding, command: request.command) == login
        else { return .failure(.certificateUnavailable) }
        do {
          let response = try await session.performBound(
            login.operation, for: login.binding, until: request.expiresAt)
          guard shouldContinue(), RemoteWebEidLogin.current(for: request.command) == login,
            case .signature(let raw) = response, let payload = login.verifiedResponse(raw)
          else { return .failure(.cardError) }
          return .success(payload)
        } catch RappHeldRequesterSession.OperationError.terminal(.userCancelled) {
          return .failure(.userCancelled)
        } catch {
          return .failure(.cardError)
        }
      }
    #endif

    internal mutating func retain() {
      availability = .retained
    }

    internal func identity(at date: Date) -> IdentityDocument? {
      guard
        let source = DocumentSource(
          remote: reader, kind: .remoteAuthentication, certificates: inventory,
          availability: availability, at: date)
      else { return nil }
      return IdentityDocument(
        documentID: document, source: source, otherSources: [],
        printedNumber: nil, holderLine: holder)
    }
  }
#endif

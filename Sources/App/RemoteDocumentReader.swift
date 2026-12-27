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
    /// One live document and one uninterrupted card presence on the selected phone.
    internal struct Selection: Equatable, Sendable {
      private let document: DocumentID
      internal let authentication: CertBundle
      internal let pairing: PersistentTokenPairing
      internal let binding: RappHeldRequesterSession.CardBinding

      internal init?(reader: RemoteDocumentReader, binding: RappHeldRequesterSession.CardBinding) {
        guard let identity = reader.identity(at: Date()),
          let leaf = identity.readiness.eligibleCertificates?.auth,
          binding.confirms(leaf, at: Date())
        else { return nil }
        document = identity.documentID
        authentication = leaf
        pairing = reader.pairing
        self.binding = binding
      }

      /// Even the same pairing can present a different card after a reconnect.
      internal func accepts(_ request: RappHeldSessionHandoff.Request) -> Bool {
        request.pairID == pairing.pairID && request.fingerprint == binding.fingerprint
          && request.keyProfile.cardKeyProfile == authentication.keyProfile
      }

      /// The session enforces its own lifetime limit even without a browser deadline.
      @MainActor
      internal func perform(
        _ operation: RappRequesterOperation, until deadline: Date
      ) async throws -> RappRequesterResponse {
        let registry = DocumentRegistry.shared
        let owner = PersistentTokenRegistry.shared
        guard registry.remoteSelection(for: operation) == self, let session = owner.holderSession,
          session.pairID == pairing.pairID, let request = owner.sessionSlot.beginRequest()
        else { throw RappRequesterClientError.transport }
        defer {
          owner.sessionSlot.endRequest(request)
          owner.yieldIdleSession()
        }
        let response = try await session.performBound(operation, for: binding, until: deadline) {
          registry.remoteSelection(for: operation) == self
        }
        guard registry.remoteSelection(for: operation) == self else {
          throw RappRequesterClientError.transport
        }
        return response
      }
    }

    private let reader = RemoteReaderID()
    private let document = DocumentID()
    internal let pairing: PersistentTokenPairing
    private let inventory: DocumentCertificates
    private let holder: String?
    /// The issuer name guides setup only and never establishes trust or a card profile.
    internal let hasEstonianIssuer: Bool
    private var availability = DocumentSource.RemoteAvailability.retained

    internal init?(pairing: PersistentTokenPairing, authentication: CertBundle) {
      guard let leaves = DocumentCertificates(auth: authentication, signing: []) else {
        return nil
      }
      self.pairing = pairing
      inventory = leaves
      let facts = CertificateFacts(der: authentication.leafDER)
      holder = facts.flatMap { DistinguishedName.holderLine(inName: $0.subjectName) }
      switch facts.flatMap({ DistinguishedName.commonName(inName: $0.issuerName) }) {
      case "ESTEID2018", "ESTEID2025":
        hasEstonianIssuer = true
      default:
        hasEstonianIssuer = false
      }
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
      availability = .confirmedAuthentication
      return true
    }

    /// Only the selected login can dispatch on this live reader.
    @MainActor
    internal func requestAuthentication(
      _ login: RemoteWebEidLogin,
      request: WebEidBridgeRequest,
      shouldContinue: @Sendable () -> Bool
    ) async -> Result<WebEidResponsePayload, WebEidCardFailure> {
      guard shouldContinue(), RemoteWebEidLogin.current(for: request.command) == login,
        Selection(reader: self, binding: login.selection.binding) == login.selection
      else { return .failure(.certificateUnavailable) }
      do {
        let response = try await login.selection.perform(login.operation, until: request.expiresAt)
        guard shouldContinue(), RemoteWebEidLogin.current(for: request.command) == login,
          case .signature(let raw) = response, let payload = login.verifiedResponse(raw)
        else { return .failure(.cardError) }
        return .success(payload)
      } catch RappHeldRequesterSession.OperationError.protocolViolation {
        return .failure(.protocolViolation)
      } catch RappHeldRequesterSession.OperationError.terminal(.userCancelled) {
        return .failure(.userCancelled)
      } catch {
        return .failure(.cardError)
      }
    }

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

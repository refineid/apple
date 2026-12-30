// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import CryptoKit
  import Foundation
  import RappEngine
  import Security

  /// Phone-side SCS verification.
  ///
  /// Own one instance per authenticated session.
  public final class ScsCustodian: Sendable {
    /// Immutable instructions for the holder prompt and card operation.
    public struct Authorization: Sendable {
      fileprivate let turn: UUID
      fileprivate let request: ScsRemoteSignature
      fileprivate let pending: ScsAgreementSlot.Pending?

      /// Live document epoch to recheck immediately before the card operation.
      public let epoch: UUID
      /// Selected certificate to recheck on the live card.
      public let leaf: Data
      /// Digest to show the holder.
      ///
      /// For CMS this is the document digest.
      public let consentDigest: Data
      /// Device-local agreement deadline, in monotonic milliseconds.
      public let agreementDeadline: UInt64?
      /// PIN role, established independently of the display wording.
      public var purpose: ScsSignPurpose { request.purpose }
      /// A handshake is a separate signature from the subsequent execute.
      public var isHandshake: Bool { pending != nil }
      /// The web origin reported by the paired computer.
      public var origin: String { request.binding.origin }
      /// The signing hash.
      public var hash: SigningHash { request.hash }
      /// Exact bytes the card signs.
      public var digest: Data { request.digest }
      /// Includes the original begin deadline even while the phone sleeps.
      public var isExpired: Bool {
        ScsRemoteSignature.now >= min(request.deadline, agreementDeadline ?? .max)
      }
    }

    private let slot = ScsAgreementSlot()

    /// Start with no pending transaction.
    public init() {
      // Each connection starts empty.
    }

    /// Revoke a turn or agreement when the session or document changes.
    public func clear() {
      slot.clear()
    }

    /// Check the admitted operation and the phone's selected certificates
    /// before asking the holder for any credential.
    public func prepare(
      operationID: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      certificates: (authentication: Data, leaf: Data),
      epoch: UUID,
      agreementDeadline: UInt64?
    ) throws -> Authorization {
      guard operation.kind == .scsSign, let binding = operation.scs,
        let key = operation.keyProfile, let algorithm = operation.algorithm
      else { throw ScsRemoteSignature.refused }
      let request = ScsRemoteSignature(
        binding: binding, keyProfile: key, algorithm: algorithm,
        digest: operation.digest, deadline: agreementDeadline ?? .max)
      return try prepare(
        operationID: operationID, request: request,
        authentication: certificates.authentication, leaf: certificates.leaf, epoch: epoch)
    }

    internal func prepare(
      operationID: RappOperationIdentifier,
      request: ScsRemoteSignature,
      authentication: Data,
      leaf: Data,
      epoch: UUID
    ) throws -> Authorization {
      let turn = UUID()
      let previous = try slot.start(turn)
      do {
        try request.check(authentication: authentication, leaf: leaf)
        return try request.authorize(
          turn: turn, identifier: operationID, epoch: epoch, leaf: leaf, previous: previous)
      } catch {
        try? slot.finish(turn, pending: nil)
        throw error
      }
    }

    /// Release a verified signature once, and remember a successful begin.
    public func finish(_ authorization: Authorization, signature: Data) throws {
      do {
        try authorization.request.verify(signature: signature, leaf: authorization.leaf)
        guard !authorization.isExpired else { throw ScsRemoteSignature.refused }
        try slot.finish(authorization.turn, pending: authorization.pending)
      } catch {
        try? slot.finish(authorization.turn, pending: nil)
        throw error
      }
    }
  }

  extension ScsRemoteSignature {
    fileprivate func authorize(
      turn: UUID,
      identifier: RappOperationIdentifier,
      epoch: UUID,
      leaf: Data,
      previous: ScsAgreementSlot.Pending?
    ) throws -> ScsCustodian.Authorization {
      var consent = digest
      var pending: ScsAgreementSlot.Pending?
      var limit: UInt64?
      switch (purpose, binding.form) {
      case (_, .begin(let service, let input)):
        guard try function().digest(input) == digest,
          deadline <= Self.now + Self.lifetime
        else { throw Self.refused }
        let evidence = try ScsAgreementEvidence(
          serviceRequest: service, signingInput: input, purpose: purpose, leaf: leaf,
          algorithm: keyAlgorithm, hash: hash)
        pending = ScsAgreementSlot.Pending(
          identifier: identifier, epoch: epoch, binding: binding,
          evidence: evidence, deadline: deadline)
        limit = deadline
      case (.authentication, .challenge(let nonce)):
        try checkChallenge(nonce, serverKey: nil)
      case (.qualified, .document):
        break
      case (.authentication, .executeChallenge(let nonce, let agreement)):
        let state = try match(previous, agreement, identifier, epoch)
        limit = state.deadline
        try checkChallenge(nonce, serverKey: state.evidence.serverKey)
      case (.qualified, .executeDocument(let agreement)):
        limit = try match(previous, agreement, identifier, epoch).deadline
      case (.qualified, .executeCMS(let agreement, let documentDigest)):
        limit = try match(previous, agreement, identifier, epoch).deadline
        let cms =
          try ScsDetachedCms
          .prepare(
            digest: documentDigest, certificates: [leaf],
            hashName: ScsKeyAlgorithm.scsName(hash: hash)
          )
          .get()
        guard documentDigest.count == digest.count,
          try function().digest(cms.signedAttributes) == digest
        else { throw Self.refused }
        consent = documentDigest
      default:
        throw Self.refused
      }
      let authorization = ScsCustodian.Authorization(
        turn: turn, request: self, pending: pending, epoch: epoch,
        leaf: leaf, consentDigest: consent, agreementDeadline: limit)
      guard !authorization.isExpired else { throw Self.refused }
      return authorization
    }

    private func match(
      _ previous: ScsAgreementSlot.Pending?,
      _ agreement: RappOperationIdentifier,
      _ identifier: RappOperationIdentifier,
      _ epoch: UUID
    ) throws -> ScsAgreementSlot.Pending {
      guard let previous, agreement == previous.identifier, identifier != agreement,
        previous.epoch == epoch, previous.origin == binding.origin,
        previous.authentication == binding.authenticationFingerprint,
        previous.certificate == binding.certificateFingerprint
      else { throw Self.refused }
      return previous
    }

    private func checkChallenge(_ nonce: Data, serverKey: String?) throws {
      var challenge = Data((binding.origin + ";").utf8) + nonce
      if let serverKey { challenge.append(Data((";" + serverKey).utf8)) }
      guard
        let checked = try? ScsAuthenticationChallenge.nonce(
          in: challenge, origin: binding.origin, serverKey: serverKey
        ), checked == nonce, try function().digest(challenge) == digest
      else { throw Self.refused }
    }
  }
#endif

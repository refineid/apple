// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && canImport(RappEngine)
  import Foundation
  import RappEngine
  import Synchronization

  /// A synchronous exchange of sealed frames between two in-memory peers.
  ///
  /// The backend grants a single turn.
  ///
  /// No queue, actor or transport is
  /// blocked waiting for the browser to continue a transaction.
  internal final class VirtualScsLink: Sendable {
    private let requester: RappOperationBridge
    private let phone: RappOperationBridge
    private let reader: VirtualScsReader
    private let authentication: Data
    private let qualified: Data
    private let epoch = UUID()
    private let custodian = ScsCustodian()
    private let connected = Mutex(true)

    internal var isCurrent: Bool { connected.withLock { $0 } }

    internal init(reader: VirtualScsReader, authentication: Data, qualified: Data) throws {
      self.reader = reader
      self.authentication = authentication
      self.qualified = qualified
      let peers = try RappOperationBridge.virtualPeers(nowMs: ScsRemoteSignature.now)
      requester = peers.requester
      phone = peers.custodian
      guard let leaf = RappCertificateFingerprint(certificate: authentication) else {
        throw ScsRemoteSignature.refused
      }
      let status = RappCardStatus(card: .present(leaf), reader: .attached, signing: .available)
      guard try Self.deliver(phone.reportCardStatus(status), to: requester) == .cardStatus(status)
      else { throw RappBindingError.ProtocolFailure }
    }

    private static func deliver(_ action: RappBridgeAction, to peer: RappOperationBridge) throws
      -> RappBridgeAction
    {
      guard case .sendFrame(let bytes, _) = action else { throw RappBindingError.ProtocolFailure }
      return peer.receiveFrame(bytes: bytes, nowMs: ScsRemoteSignature.now)
    }

    internal func exchange(_ request: ScsRemoteSignature) throws -> (RappOperationIdentifier, Data)
    {
      let now = ScsRemoteSignature.now
      guard !Thread.isMainThread, isCurrent, now < request.deadline else {
        throw ScsRemoteSignature.refused
      }
      let identifier = try RappPlatformEntropy().operationID()
      let frame = try requester.beginScsSign(
        operationId: identifier,
        request: RappScsRequest(
          binding: request.binding, keyProfile: request.keyProfile.binding,
          algorithm: request.algorithm.binding, digest: request.digest),
        localStartMs: now, expiresAfterMs: request.deadline - now)
      do {
        guard
          case .custodianStep(identifier, .inspectPrerequisites, let descriptor) =
            try Self.deliver(frame, to: phone)
        else { throw RappBindingError.ProtocolFailure }
        let answer = try respond(to: descriptor, identifier: identifier)
        switch try Self.deliver(answer, to: requester) {
        case .completed(identifier, .signature(let raw)):
          return (identifier, raw)
        case .terminal(identifier, _):
          throw ScsRemoteSignature.refused
        default:
          throw RappBindingError.ProtocolFailure
        }
      } catch let failure as ScsBackendFailure {
        throw failure
      } catch {
        connected.withLock { $0 = false }
        custodian.clear()
        _ = phone.closeSession()
        _ = requester.closeSession()
        throw ScsBackendFailure.signingUnavailable("virtual session closed")
      }
    }

    private func respond(
      to descriptor: RappOperationDescriptor, identifier: RappOperationIdentifier
    ) throws -> RappBridgeAction {
      let operation = RappOperationDriver.Operation(descriptor)
      guard let binding = operation.scs, binding.origin == reader.requiredOrigin else {
        return try phone.requestInvalidOrUnsupported(operationId: identifier)
      }
      let authorization: ScsCustodian.Authorization
      do {
        let deadline: UInt64?
        if case .begin = binding.form {
          deadline = try phone.scsAgreementDeadline(operationId: identifier)
        } else {
          deadline = nil
        }
        authorization = try custodian.prepare(
          operationID: identifier, operation: operation,
          certificates: (
            authentication, binding.kind == .authentication ? authentication : qualified
          ),
          epoch: epoch, agreementDeadline: deadline)
      } catch {
        return try phone.requestInvalidOrUnsupported(operationId: identifier)
      }
      try simulateApproval(identifier, descriptor: descriptor)
      let signature: Data
      do {
        guard ScsRemoteSignature.now < (try phone.scsDeadline(operationId: identifier))
        else { throw ScsRemoteSignature.refused }
        signature = try reader.signDigest(authorization)
        try custodian.finish(authorization, signature: signature)
      } catch {
        custodian.clear()
        return try phone.operationFailed(operationId: identifier)
      }
      return try phone.completeSignature(operationId: identifier, signature: signature)
    }

    /// The virtual reader alone simulates the holder's fresh approval for each test turn.
    private func simulateApproval(
      _ identifier: RappOperationIdentifier, descriptor: RappOperationDescriptor
    ) throws {
      guard
        try phone.prerequisitesComplete(operationId: identifier, nowMs: ScsRemoteSignature.now)
          == .custodianStep(identifier, .awaitUserApproval, descriptor)
      else { throw RappBindingError.ProtocolFailure }
      let prompt = try phone.reportProgress(operationId: identifier, event: .consentShown)
      guard try Self.deliver(prompt, to: requester) == .progress(identifier, .consentShown),
        try phone.approve(operationId: identifier, approvedAtMs: ScsRemoteSignature.now)
          == .custodianStep(identifier, .executeCardCommand, descriptor)
      else { throw RappBindingError.ProtocolFailure }
    }
  }
#endif

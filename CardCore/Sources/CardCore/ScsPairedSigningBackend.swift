// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import CryptoKit
  import Foundation
  import RappEngine
  import Security

  /// Browser-host adapter to one selected, continuously present RAPP offer.
  ///
  /// The transport gets a typed digest request and no card credential API.
  public final class ScsPairedSigningBackend: ScsSigningBackend, Sendable {
    private let origin: String
    private let authentication: Data
    private let qualified: @Sendable () -> Data?
    private let binding: ScsDocumentBinding
    private let epoch = UUID()
    private let slot = ScsAgreementSlot()
    private let isCurrent: @Sendable () -> Bool
    private let exchange: @Sendable (ScsRemoteSignature) throws -> (RappOperationIdentifier, Data)

    /// The one allowed browser origin.
    public var requiredOrigin: String? { origin }

    /// A disconnected or withdrawn offer cannot be revived by reconnecting.
    public var documentBinding: ScsDocumentBinding? {
      guard isCurrent() else {
        slot.clear()
        return nil
      }
      return binding
    }

    /// Pin the exact origin, session and selection for this server instance.
    @preconcurrency
    public convenience init(
      origin: String,
      authentication: Data,
      qualified: Data?,
      binding: ScsDocumentBinding,
      isCurrent: @escaping @Sendable () -> Bool,
      exchange: @escaping @Sendable (ScsRemoteSignature) throws -> (RappOperationIdentifier, Data)
    ) throws {
      try self.init(
        origin: origin, authentication: authentication, qualified: { qualified },
        binding: binding, isCurrent: isCurrent, exchange: exchange)
    }

    /// Resolve the signature leaf only on first use of that role.
    @preconcurrency
    public init(
      origin: String,
      authentication: Data,
      qualified: @escaping @Sendable () -> Data?,
      binding: ScsDocumentBinding,
      isCurrent: @escaping @Sendable () -> Bool,
      exchange: @escaping @Sendable (ScsRemoteSignature) throws -> (RappOperationIdentifier, Data)
    ) throws {
      guard ScsOriginPolicy.refusal(forPresentOrigin: origin) == nil,
        Self.profile(authentication) != nil
      else { throw ScsRemoteSignature.refused }
      self.origin = origin
      self.authentication = authentication
      self.qualified = qualified
      self.binding = binding
      self.isCurrent = isCurrent
      self.exchange = exchange
    }

    private static func profile(_ leaf: Data) -> CardKeyProfile? {
      guard let certificate = SecCertificateCreateWithData(nil, leaf as CFData) else { return nil }
      return CardKeyProfile.resolve(fromCertificate: certificate)
    }

    /// Only the role-specific certificate is disclosed.
    public func certificateChain(for purpose: ScsSignPurpose) -> [Data] {
      guard documentBinding != nil else { return [] }
      if purpose == .authentication { return [authentication] }
      guard let leaf = qualified(), leaf != authentication, Self.profile(leaf) != nil,
        documentBinding != nil
      else { return [] }
      return [leaf]
    }

    /// Select the key family from this offer's public certificate.
    public func keyAlgorithm(for leaf: Data) -> ScsKeyAlgorithm? {
      guard leaf == authentication || leaf == qualified(), let profile = Self.profile(leaf)
      else { return nil }
      return profile.keyType == kSecAttrKeyTypeRSA as String ? .rsa : .ecdsa
    }

    /// Consume the previous agreement before dispatch, with no retry path.
    public func sign(_ request: ScsSignRequest) throws -> Data {
      let turn = UUID()
      let previous = try slot.start(turn)
      do {
        let remote = try prepare(request, previous: previous)
        let proof = try evidence(remote, leaf: request.expectedLeaf)
        guard documentBinding != nil, !request.isExpired, ScsRemoteSignature.now < remote.deadline
        else { throw ScsRemoteSignature.refused }
        let (identifier, signature) = try exchange(remote)
        let verified = try request.verifiedSignature(signature)
        guard documentBinding != nil, !request.isExpired, ScsRemoteSignature.now < remote.deadline
        else { throw ScsRemoteSignature.refused }
        let pending = proof.map { evidence in
          ScsAgreementSlot.Pending(
            identifier: identifier, epoch: epoch, binding: remote.binding,
            evidence: evidence, deadline: remote.deadline)
        }
        try slot.finish(turn, pending: pending)
        return verified
      } catch {
        try? slot.finish(turn, pending: nil)
        throw error
      }
    }

    private func evidence(
      _ remote: ScsRemoteSignature, leaf: Data
    ) throws -> ScsAgreementEvidence? {
      guard case .begin(let service, let input) = remote.binding.form else { return nil }
      return try ScsAgreementEvidence(
        serviceRequest: service, signingInput: input, purpose: remote.purpose,
        leaf: leaf, algorithm: remote.keyAlgorithm, hash: remote.hash)
    }

    private func prepare(
      _ request: ScsSignRequest,
      previous: ScsAgreementSlot.Pending?
    ) throws -> ScsRemoteSignature {
      let now = ScsRemoteSignature.now
      let uptime = DispatchTime.now().uptimeNanoseconds
      let nanosPerMillisecond: UInt64 = 1_000_000
      guard request.deadline.uptimeNanoseconds > uptime,
        request.origin == origin,
        certificateChain(for: request.purpose).first == request.expectedLeaf,
        let profile = Self.profile(request.expectedLeaf),
        let authenticationID = RappCertificateFingerprint(certificate: authentication),
        let selected = RappCertificateFingerprint(certificate: request.expectedLeaf),
        let function = WebEidHashFunction.allCases.first(where: { $0.signingHash == request.hash }),
        let digest = function.digest(request.data),
        let algorithm = RappOperationDriver.SignatureAlgorithm(
          SigningAlgorithm(
            hash: request.hash,
            scheme: keyAlgorithm(for: request.expectedLeaf) == .rsa ? .rsaPkcs1 : .ecdsa))
      else { throw ScsRemoteSignature.refused }
      var deadline =
        now
        + min(
          ScsRemoteSignature.lifetime,
          (request.deadline.uptimeNanoseconds - uptime) / nanosPerMillisecond)
      let form = try form(request, previous: previous, selected: selected, deadline: &deadline)
      let remote = ScsRemoteSignature(
        binding: RappScsBinding(
          origin: origin, kind: request.purpose == .authentication ? .authentication : .signature,
          authenticationFingerprint: authenticationID, certificateFingerprint: selected, form: form),
        keyProfile: .init(profile), algorithm: algorithm, digest: digest, deadline: deadline)
      try remote.check(authentication: authentication, leaf: request.expectedLeaf)
      return remote
    }

    private func form(
      _ request: ScsSignRequest,
      previous: ScsAgreementSlot.Pending?,
      selected: RappCertificateFingerprint,
      deadline: inout UInt64
    ) throws -> RappScsBinding.Form {
      func agreement(_ key: String) throws -> RappOperationIdentifier {
        guard let previous, previous.certificate == selected, previous.evidence.serverKey == key,
          previous.epoch == epoch
        else { throw ScsRemoteSignature.refused }
        deadline = min(deadline, previous.deadline)
        return previous.identifier
      }
      switch request.operation {
      case .authenticationChallenge(let key):
        let prefix = Data((origin + ";").utf8)
        let suffix = Data((key.map { ";" + $0 } ?? "").utf8)
        guard request.data.starts(with: prefix), request.data.suffix(suffix.count) == suffix,
          request.data.count > prefix.count + suffix.count
        else { throw ScsRemoteSignature.refused }
        let nonce = Data(request.data.dropFirst(prefix.count).dropLast(suffix.count))
        if let key { return .executeChallenge(nonce: nonce, agreement: try agreement(key)) }
        return .challenge(nonce: nonce)
      case .beginHandshake(_, let service):
        return .begin(serviceRequest: service, signingInput: request.data)
      case .cmsPades(let digest, let key):
        return .executeCMS(agreement: try agreement(key), documentDigest: digest)
      case .document(let key):
        if let key { return .executeDocument(agreement: try agreement(key)) }
        return .document
      }
    }
  }
#endif

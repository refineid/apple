// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine
  import Security

  /// The confirmed offer and challenge selected when Safari opens the sheet.
  internal struct RemoteWebEidLogin: Equatable, Sendable {
    private let document: DocumentID
    private let pairing: PersistentTokenPairing
    internal let binding: RappHeldRequesterSession.CardBinding
    private let leaf: CertBundle
    internal let operation: RappRequesterOperation

    internal init?(
      reader: RemoteDocumentReader,
      binding: RappHeldRequesterSession.CardBinding,
      command: WebEidCommand
    ) {
      guard case .authenticate(let origin, let nonce, _) = command,
        let identity = reader.identity(at: Date()), identity.readiness.canAuthenticate,
        let auth = identity.certificates?.auth,
        RappCertificateFingerprint(certificate: auth.leafDER) == binding.fingerprint
      else { return nil }
      let parameters = WebEidCrypto.authParameters(for: auth.keyProfile)
      guard let algorithm = RappOperationDriver.SignatureAlgorithm(parameters.cardAlgorithm),
        let nonceHash = parameters.hashFunction.digest(Data(nonce.utf8)),
        let digest = WebEidCrypto.authenticationDigest(
          origin: origin, challengeNonce: nonce, hashFunction: parameters.hashFunction)
      else { return nil }
      document = identity.documentID
      pairing = reader.pairing
      self.binding = binding
      leaf = auth
      operation = .webEidAuthentication(
        binding: RappWebEidBinding(
          origin: origin.value, certificate: binding.fingerprint, nonceHash: nonceHash),
        keyProfile: RappOperationDriver.KeyProfile(auth.keyProfile),
        algorithm: algorithm, digest: digest)
    }

    /// The caller cannot supply a PIN or substitute a different card.
    @MainActor
    internal static func current(for command: WebEidCommand) -> Self? {
      let registry = PersistentTokenRegistry.shared
      guard PersistentTokenRegistry.followsPhone, !CardPresence.shared.isReaderCardPresent,
        let reader = DocumentRegistry.shared.phone,
        let session = registry.holderSession, let liveBinding = session.cardBinding,
        reader.pairing.pairID == session.pairID,
        PersistentTokenRegistry.pairedPhoneID(in: RappDeviceVault()) == session.pairID,
        registry.certificatePairID == session.pairID,
        registry.identityOffer.standing == .confirmed
      else { return nil }
      return Self(reader: reader, binding: liveBinding, command: command)
    }

    /// Only a response verified with the original authentication leaf reaches Safari.
    internal func verifiedResponse(_ raw: Data) -> WebEidResponsePayload? {
      let parameters = WebEidCrypto.authParameters(for: leaf.keyProfile)
      guard case .webEidAuthentication(_, _, _, let digest) = operation,
        let certificate = SecCertificateCreateWithData(nil, leaf.leafDER as CFData),
        let key = SecCertificateCopyKey(certificate),
        WebEidCrypto.verifyRawSignature(
          raw, overDigest: digest, hashFunction: parameters.hashFunction,
          profile: leaf.keyProfile, publicKey: key)
      else { return nil }
      return WebEidCrypto.makeAuthenticationResponse(
        certificateDER: leaf.leafDER, jwsAlgorithm: parameters.jwsAlgorithm,
        rawSignature: raw, appVersion: WebEidCardRunner.currentAppVersion())
    }
  }
#endif

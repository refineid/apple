// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine
  import Security

  /// The confirmed offer and challenge selected when Safari opens the sheet.
  internal struct RemoteWebEidLogin: Equatable, Sendable {
    internal let selection: RemoteDocumentReader.Selection
    internal let operation: RappRequesterOperation

    internal init?(selection: RemoteDocumentReader.Selection, command: WebEidCommand) {
      guard case .authenticate(let origin, let nonce, _) = command else { return nil }
      let auth = selection.authentication
      let parameters = WebEidCrypto.authParameters(for: auth.keyProfile)
      guard let algorithm = RappOperationDriver.SignatureAlgorithm(parameters.cardAlgorithm),
        let nonceHash = parameters.hashFunction.digest(Data(nonce.utf8)),
        let digest = WebEidCrypto.authenticationDigest(
          origin: origin, challengeNonce: nonce, hashFunction: parameters.hashFunction)
      else { return nil }
      self.selection = selection
      operation = .webEidAuthentication(
        binding: RappWebEidBinding(
          origin: origin.value, certificate: selection.binding.fingerprint, nonceHash: nonceHash),
        keyProfile: RappOperationDriver.KeyProfile(auth.keyProfile),
        algorithm: algorithm, digest: digest)
    }

    /// The caller cannot supply a PIN or substitute a different card.
    @MainActor
    internal static func current(for command: WebEidCommand) -> Self? {
      guard let selected = DocumentRegistry.shared.remoteSelection else { return nil }
      return Self(selection: selected, command: command)
    }

    /// Only a response verified with the original authentication leaf reaches Safari.
    internal func verifiedResponse(_ raw: Data) -> WebEidResponsePayload? {
      let leaf = selection.authentication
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

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoKit
import Foundation
import Security

extension DocumentSigner {
  /// A selected RAPP phone is the signing device only while remote use is
  /// on and no card is in a local reader: a local card overrides the phone.
  ///
  /// The two paths never silently retry one another after an
  /// authenticated or credential-bearing operation has begun.
  @MainActor internal static var usesRappSigning: Bool {
    #if REFINEID_REMOTE_CARD
      !SupportedCardTransports.offersNearField
        && PersistentTokenRegistry.remoteUseOn
        && !CardPresence.shared.blocksPhone
        && (try? RappDeviceVault().selectedPairID()) != nil
    #else
      false
    #endif
  }

  /// This notice belongs only to a currently confirmed phone identity.
  @MainActor internal static var remoteRequiresInitialPin2Change: Bool {
    #if REFINEID_REMOTE_CARD
      guard usesRappSigning, let phone = DocumentRegistry.shared.remoteSelection,
        let status = PersistentTokenRegistry.shared.holderCardStatus,
        case .present(let fingerprint) = status.card,
        fingerprint == phone.binding.fingerprint
      else { return false }
      return status.signing == .pin2ChangeRequired
    #else
      false
    #endif
  }

  #if REFINEID_REMOTE_CARD
    @MainActor internal static var selectedPhone: RemoteDocumentReader.Selection? {
      guard Self.usesRappSigning,
        let phone = DocumentRegistry.shared.remoteSelection(for: .readSignatureCertificate),
        (try? RappDeviceVault().selectedPairID()) == phone.pairing.pairID
      else { return nil }
      return phone
    }

    /// Builds the same locally verified card material as the reader path while
    /// delegating only the certificate read and PIN 2 card signature to the
    /// explicitly paired phone.
    internal static func remoteCardMaterial(
      phone: RemoteDocumentReader.Selection,
      prepared: PdfSignaturePlaceholder,
      documentName: String,
      byteRangeDigest: Data,
      expectedCertificate: Data?
    ) async throws -> CardMaterial {
      let product = try await Self.remoteQualifiedSignature(
        phone: phone,
        documentName: documentName,
        containedFiles: [],
        expectedCertificate: expectedCertificate
      ) { certificate in
        QualifiedDocumentCms.signedAttributes(
          byteRangeDigest: byteRangeDigest,
          signerCertificate: certificate
        )
      }
      return CardMaterial(
        placeholder: prepared,
        signedAttributes: product.content,
        signature: product.signature,
        certificate: product.certificate,
        profile: product.profile
      )
    }
  #endif

  #if REFINEID_REMOTE_CARD
    /// Performs one remote qualified-signature operation.
    ///
    /// The requester sends only the digest and public algorithm metadata;
    /// PIN 2 exists solely in the phone authorization UI and its NFC card
    /// session.
    ///
    /// For a package, `documentName` is the package's own name and
    /// `containedFiles` the names of the files it holds, in container order
    /// (RAPP v26.12.29 §9.3); empty for a single document.
    internal static func remoteQualifiedSignature(
      phone: RemoteDocumentReader.Selection,
      documentName: String,
      containedFiles: [String],
      expectedCertificate: Data?,
      content: @escaping @Sendable (Data) -> Data
    ) async throws -> CardMaintenance.QualifiedProduct {
      Self.report(.phone)
      let certificate = try await Self.remoteSignatureCertificate(for: phone)
      guard
        CardMaintenance.qualifiedCertificate(
          certificate, matches: expectedCertificate
        )
      else {
        throw Failure.stampSignerChanged
      }
      // Judged before the phone is asked, so its PIN 2 prompt never
      // appears for a signature this build would refuse.
      let trustedAnchors = await Self.fetchTrustedListIssuingAnchors()
      Self.report(.checkingCertificate)
      if let refusal = Self.signerRefusal(certificate, trustedAnchors: trustedAnchors) {
        throw Failure.validation(refusal)
      }
      do {
        return try await Self.executeRemoteQualifiedSignature(
          phone: phone,
          documentName: documentName,
          containedFiles: containedFiles,
          certificate: certificate,
          content: content)
      } catch Failure.remote(.unverifiedSignature) {
        // The card on the phone is not the one the certificate was read
        // from; the next signature reads it again.
        await Self.remoteCertificates.forget(phone.binding)
        throw Failure.remote(.unverifiedSignature)
      }
    }
  #endif

  #if REFINEID_REMOTE_CARD
    private static func executeRemoteQualifiedSignature(
      phone: RemoteDocumentReader.Selection,
      documentName: String,
      containedFiles: [String],
      certificate: Data,
      content: (Data) -> Data
    ) async throws -> CardMaintenance.QualifiedProduct {
      guard
        let securityCertificate = SecCertificateCreateWithData(
          nil, certificate as CFData
        ),
        let publicKey = SecCertificateCopyKey(securityCertificate),
        let leaf = CertBundle(leafDER: certificate, issuerDER: nil, role: .qualifiedSignature),
        leaf.isCurrent(at: Date())
      else {
        throw Failure.remote(.unusableCertificate)
      }

      let profile = leaf.keyProfile
      let signedContent = content(certificate)
      let digest = Data(SHA384.hash(data: signedContent))
      guard
        let request = profile.qualifiedDocumentRequest(digest: digest),
        let remoteAlgorithm = RappOperationDriver.SignatureAlgorithm(request.algorithm)
      else {
        throw Failure.remote(.unusableCertificate)
      }

      Self.report(.phone)
      let operation = RappRequesterOperation.documentSigning(
        document: RappSigningDocument(name: documentName, containedFiles: containedFiles),
        keyProfile: RappOperationDriver.KeyProfile(profile),
        algorithm: remoteAlgorithm,
        digest: digest)
      // Losing the response does not prove that the phone never used PIN 2.
      // A new attempt requires a new user action.
      guard case .signature(let signature) = try await phone.signingResponse(operation)
      else { throw Failure.remote(.noSignature) }
      guard let wireSignature = request.verifiedRemoteSignature(signature, from: publicKey) else {
        throw Failure.remote(.unverifiedSignature)
      }
      return CardMaintenance.QualifiedProduct(
        signature: wireSignature,
        content: signedContent,
        certificate: certificate,
        profile: profile
      )
    }
  #endif
}

#if REFINEID_REMOTE_CARD
  extension RemoteDocumentReader.Selection {
    @MainActor
    internal func signingResponse(
      _ operation: RappRequesterOperation
    ) async throws -> RappRequesterResponse {
      guard DocumentSigner.selectedPhone == self else { throw RappRequesterClientError.transport }
      let response: RappRequesterResponse
      do {
        response = try await perform(operation, until: .distantFuture)
      } catch RappHeldRequesterSession.OperationError.protocolViolation {
        throw DocumentSigner.Failure.remote(.protocolViolation)
      } catch {
        throw PersistentTokenRegistry.clientError(error)
      }
      guard DocumentSigner.selectedPhone == self else { throw RappRequesterClientError.transport }
      return response
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension DocumentSigner {
  #if REFINEID_REMOTE_CARD
    /// The paired phone's qualified signature certificate, read once per
    /// uninterrupted card presence and shared by every signature that needs it.
    ///
    /// A read already under way is joined rather than repeated, so a
    /// document chosen before Sign is pressed has its certificate ready
    /// by the time the phone is asked to sign.
    internal actor RemoteCertificateStore {
      private var binding: RappHeldRequesterSession.CardBinding?
      private var read: Task<Data, Error>?

      /// The certificate for this card presence, reading it with `fetch` when none
      /// is held or under way.
      internal func certificate(
        for binding: RappHeldRequesterSession.CardBinding,
        fetch: @escaping @Sendable () async throws -> Data
      ) async throws -> Data {
        if binding != self.binding {
          self.binding = binding
          read = nil
        }
        let current: Task<Data, Error>
        if let read {
          current = read
        } else {
          current = Task.detached(priority: .userInitiated) { try await fetch() }
          read = current
        }
        do {
          return try await current.value
        } catch {
          if read == current { read = nil }
          // A failed certificate read cannot be an uncertain signing outcome.
          if let client = error as? RappRequesterClientError,
            client == .terminal(.cardError) || client == .terminal(.operationFailed)
          {
            throw Failure.remote(.certificateReadFailed)
          }
          throw error
        }
      }

      /// Forgets the held certificate, as when the phone signed with a
      /// different one.
      internal func forget(_ binding: RappHeldRequesterSession.CardBinding) {
        guard binding == self.binding else { return }
        read = nil
      }
    }

    /// The process-wide certificate held for the selected pairing.
    internal static let remoteCertificates = RemoteCertificateStore()

  #endif

  /// Reads the paired phone's signature certificate ahead of a
  /// signature, when the phone is the one that will sign.
  @MainActor
  internal static func prepareRemoteSigning() {
    #if REFINEID_REMOTE_CARD
      guard let phone = Self.selectedPhone else { return }
      Task.detached(priority: .utility) {
        _ = try? await Self.remoteSignatureCertificate(for: phone)
      }
    #endif
  }

  #if REFINEID_REMOTE_CARD
    /// Recheck the selection even when joining a read already in flight.
    @MainActor
    internal static func remoteSignatureCertificate(
      for phone: RemoteDocumentReader.Selection
    ) async throws -> Data {
      guard selectedPhone == phone else { throw RappRequesterClientError.transport }
      let certificate = try await Self.remoteCertificates.certificate(for: phone.binding) {
        guard
          case .signatureCertificate(let der) = try await phone.signingResponse(
            .readSignatureCertificate),
          let leaf = CertBundle(leafDER: der, issuerDER: nil, role: .qualifiedSignature),
          leaf.isCurrent(at: Date())
        else { throw Failure.remote(.unusableCertificate) }
        return der
      }
      try Task.checkCancellation()
      guard selectedPhone == phone else { throw RappRequesterClientError.transport }
      guard let leaf = CertBundle(leafDER: certificate, issuerDER: nil, role: .qualifiedSignature),
        leaf.isCurrent(at: Date())
      else {
        await Self.remoteCertificates.forget(phone.binding)
        throw Failure.remote(.unusableCertificate)
      }
      return certificate
    }
  #endif
}

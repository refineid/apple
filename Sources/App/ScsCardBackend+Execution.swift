// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_SCS
  import CardCore
  import Foundation
  import Security

  extension ScsCardBackend {
    private struct PreparedCeremony {
      let serial: ChipSerial
      let request: ScsSignRequest
      let role: CredentialRole
      let signerName: String?
      let digest: Data
      let algorithm: SigningAlgorithm
      let expectedSignatureLength: ExpectedResponseLength?
    }

    private static func contextRefusal(
      _ operations: CardOperations,
      purpose: ScsSignPurpose
    ) -> ScsBackendFailure? {
      guard (try? operations.resolveCredentialReferences()) == .organization else {
        return nil
      }
      guard OrganizationCardSupport.isEnabled else {
        return .signingUnavailable("organization card not supported in this build")
      }
      guard purpose == .qualified else {
        return nil
      }
      do {
        try operations.selectEsignDirectory()
        return nil
      } catch {
        ScsLog.error("backend: signature directory unavailable")
        return .signingUnavailable("signature directory unavailable")
      }
    }

    private static func signerSummary(of certificate: SecCertificate) -> String? {
      let summary = SecCertificateCopySubjectSummary(certificate) as String?
      return ScsOriginPolicy.sanitizedSignerName(summary)
    }

    internal func performSign(
      _ operations: CardOperations,
      request: ScsSignRequest,
      digest: Data,
      exchange: ScsCardExchange
    ) -> Result<Data, ScsBackendFailure> {
      let purpose = request.purpose
      guard !request.isExpired,
        let serial = try? operations.readChipSerial(),
        let leaf = freshLeaf(operations, purpose: purpose, serial: serial),
        leaf == request.expectedLeaf,
        let cert = SecCertificateCreateWithData(nil, leaf as CFData),
        let profile = CardKeyProfile.resolve(fromCertificate: cert)
      else {
        return .failure(.signingUnavailable("card certificate unavailable"))
      }
      if let refused = Self.contextRefusal(operations, purpose: purpose) {
        return .failure(refused)
      }
      let role: CredentialRole = purpose == .authentication ? .pin1 : .pin2
      guard
        let probe = try? operations.probeRetryCounter(role: role),
        RetryFloor.evaluate(probeOutcome: probe) == .proceed
      else {
        return .failure(.credentialRefused("credential retry state refuses the sign"))
      }
      if case .throttled(let reason) = rateLimiter.checkAndRecordPrompt(
        origin: request.origin, at: Date())
      {
        return .failure(.policyRefused(reason))
      }
      let scheme: SigningScheme =
        switch profile {
        case .ecdsaP256, .ecdsaP384:
          .ecdsa
        case .rsa2048, .rsa3072:
          .rsaPkcs1
        }
      let ceremony = PreparedCeremony(
        serial: serial,
        request: request,
        role: role,
        signerName: Self.signerSummary(of: cert),
        digest: digest,
        algorithm: SigningAlgorithm(hash: request.hash, scheme: scheme),
        expectedSignatureLength: profile.expectedSignatureLength
      )
      return verifyAndSign(operations, ceremony: ceremony, exchange: exchange)
    }

    private func freshLeaf(
      _ operations: CardOperations, purpose: ScsSignPurpose, serial: ChipSerial
    ) -> Data? {
      let key: CardSigningKey = purpose == .authentication ? .authentication : .qualifiedSignature
      let slot: CertificateSlot = purpose == .authentication ? .authentication : .qualifiedSignature
      guard let leaf = try? operations.readCertificate(slot),
        operations.canPublishCertificate(key, leaf: leaf)
      else {
        leafCache.withLock { $0.invalidate() }
        return nil
      }
      leafCache.withLock { $0.store(leaf: leaf, for: purpose, serial: serial) }
      return leaf
    }

    internal func currentLeaf(for purpose: ScsSignPurpose) -> Data? {
      let resolved = withCard(timeoutSeconds: Self.readTimeoutSeconds) { [self] operations in
        resolveSessionLeaf(operations, purpose: purpose)
      }
      if resolved == nil {
        leafCache.withLock { $0.invalidate() }
      }
      return resolved
    }

    internal func resolveSessionLeaf(
      _ operations: CardOperations,
      purpose: ScsSignPurpose
    ) -> Data? {
      guard let serial = try? operations.readChipSerial() else {
        leafCache.withLock { $0.invalidate() }
        return nil
      }
      let key: CardSigningKey = purpose == .authentication ? .authentication : .qualifiedSignature
      guard let cached = leafCache.withLock({ $0.cachedLeaf(for: purpose, serial: serial) }) else {
        return freshLeaf(operations, purpose: purpose, serial: serial)
      }
      guard operations.canPublishCertificate(key, leaf: cached) else {
        leafCache.withLock { $0.invalidate() }
        return nil
      }
      return cached
    }

    private func verifyAndSign(
      _ operations: CardOperations,
      ceremony: PreparedCeremony,
      exchange: ScsCardExchange
    ) -> Result<Data, ScsBackendFailure> {
      let context = ScsPinPrompt.Context(
        role: ceremony.role,
        origin: ceremony.request.origin,
        purpose: ceremony.request.purpose,
        signerName: ceremony.signerName,
        sha256Hex: ceremony.request.sha256Hex
      )
      guard !ceremony.request.isExpired else {
        return .failure(.credentialRefused("transaction expired"))
      }
      let entered = ScsPinPrompt.request(context: context, exchange: exchange)
      guard
        exchange.liveBinding != nil,
        let currentSerial = try? operations.readChipSerial(),
        currentSerial == ceremony.serial
      else {
        rateLimiter.recordRefusal(origin: ceremony.request.origin, at: Date())
        leafCache.withLock { $0.invalidate() }
        return .failure(.credentialRefused("card was changed or removed during prompt"))
      }
      return authorize(entered, operations: operations, ceremony: ceremony, exchange: exchange)
    }

    private func authorize(
      _ entered: consuming ScsEnteredPin,
      operations: CardOperations,
      ceremony: PreparedCeremony,
      exchange: ScsCardExchange
    ) -> Result<Data, ScsBackendFailure> {
      do {
        switch consume entered {
        case .pin1(let pin):
          guard !ceremony.request.isExpired, exchange.beginVerification() else {
            return .failure(.credentialRefused("card selection expired"))
          }
          try operations.verifyPin1(pin.consumeForSingleTransmission())
          guard !ceremony.request.isExpired, exchange.liveBinding != nil else {
            return .failure(.credentialRefused("card selection expired"))
          }
          publishHolderNotice(nil, exchange: exchange)
          return .success(
            try operations.computeAuthenticationSignature(
              overDigest: ceremony.digest,
              algorithm: ceremony.algorithm,
              expectedSignatureLength: ceremony.expectedSignatureLength
            )
          )

        case .pin2(let pin):
          guard !ceremony.request.isExpired, exchange.beginVerification() else {
            return .failure(.credentialRefused("card selection expired"))
          }
          try operations.verifyPin2(pin.consumeForSingleTransmission())
          guard !ceremony.request.isExpired, exchange.liveBinding != nil else {
            return .failure(.credentialRefused("card selection expired"))
          }
          publishHolderNotice(nil, exchange: exchange)
          return .success(
            try operations.computeQualifiedSignature(
              overDigest: ceremony.digest,
              algorithm: ceremony.algorithm,
              expectedSignatureLength: ceremony.expectedSignatureLength
            )
          )

        case .invalidFormat:
          rateLimiter.recordRefusal(origin: ceremony.request.origin, at: Date())
          return .failure(.credentialRefused("PIN format invalid"))

        case .cancelled:
          rateLimiter.recordRefusal(origin: ceremony.request.origin, at: Date())
          return .failure(.credentialRefused("PIN entry was cancelled"))

        case .busy:
          return .failure(.policyRefused("another signature prompt is already active"))
        }
      } catch {
        return .failure(mapCardError(error, origin: ceremony.request.origin, exchange: exchange))
      }
    }

    private func mapCardError(
      _ error: any Error, origin: String?, exchange: ScsCardExchange
    ) -> ScsBackendFailure {
      switch error {
      case CardOperationError.pinRejected(let remaining):
        rateLimiter.recordRefusal(origin: origin, at: Date())
        let notice =
          if remaining.attemptsRemaining == 1 {
            String(localized: "PIN rejected (1 attempt remaining)")
          } else {
            String(
              localized: "PIN rejected (\(Int64(remaining.attemptsRemaining)) attempts remaining)")
          }
        publishHolderNotice(notice, exchange: exchange)
        return .credentialRefused("PIN rejected")

      case CardOperationError.pinBlocked:
        publishHolderNotice(String(localized: "PIN is blocked on the card"), exchange: exchange)
        return .credentialRefused("credential blocked")

      case CardOperationError.credentialInvalidated:
        return .credentialRefused("credential invalidated")

      default:
        ScsLog.error("backend: sign chain failed")
        return .signingUnavailable("sign chain failed")
      }
    }

    private func publishHolderNotice(_ message: String?, exchange: ScsCardExchange) {
      Task { @MainActor in
        guard exchange.binding != nil else { return }
        ScsService.shared.setHolderNotice(message)
      }
    }
  }
#endif

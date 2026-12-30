// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension CardOperations {
  /// Only certificate navigation may elide an implicit application select.
  ///
  /// Explicit selects and PIN-opened channels keep their own semantics.
  internal var canReadSelectedApplication: Bool {
    guard channelPin == nil, resolvedNumbering?.isEstonian != true,
      let secure = channel as? SecureMessagingChannel, !secure.failed
    else { return false }
    return secure.pkcs15Selected
  }

  /// Only the registered Finnish antenna route knows the exact size in advance.
  ///
  /// A protected length refusal leaves the file selected at offset zero.
  internal func matchCitizenCertificate(_ expected: Data) throws {
    guard !expected.isEmpty, expected.count <= ReadOffset.maximumAddressableLength,
      let secure = channel as? SecureMessagingChannel, let count = UInt16(exactly: expected.count)
    else { throw CardOperationError.travelDocumentMismatch }
    try selectPkcs15Application()
    try selectFirstThatSucceeds([
      .selectElementaryFile(.authCertificate),
      .selectFile(.authCertificate, selectionP1: Iso7816Values.selectByFileIdP1),
    ])
    if expected.count > ExpectedResponseLength.maximum,
      let bytes = try secure.readSelectedCertificate(count: count)
    {
      guard bytes == expected else { throw CardOperationError.travelDocumentMismatch }
      return
    }
    var assembler = BinaryReadAssembler(mode: .certificate, chunkLength: secure.readChunkLength)
    guard try drive(&assembler) == expected else {
      throw CardOperationError.travelDocumentMismatch
    }
  }

  /// Reads one certificate's DER bytes from its slot.
  ///
  /// Tries each of the slot's documented locations in order: navigates
  /// to its directory, selects the certificate EF, and reads it to the
  /// end. A refused SELECT moves on to the next location - that answer
  /// is what distinguishes the citizen layout from the organization
  /// one - and so does a refused read: the organization card answers
  /// success to a select-by-identifier of a file it does not have,
  /// then refuses READ BINARY with no current file, which is the same
  /// "not here" answer wearing a select that lied. Returns the raw
  /// DER: CardCore never parses X.509 - the platform does
  /// (`SecCertificateCreateWithData`). A slot absent everywhere
  /// answers its last failure, so callers can treat it as "not
  /// provisioned".
  public func readCertificate(_ slot: CertificateSlot) throws -> Data {
    if referenceMemo.resolved == .estonian2018 {
      return try readEstonian2018Certificate(slot)
    }
    if referenceMemo.resolved == .estonian2025 {
      switch slot {
      case .authentication, .qualifiedSignature:
        return try readEstonian2025Certificate(slot)

      case .issuing, .root, .secondAuthentication, .secondQualifiedSignature:
        throw CardOperationError.selectRejected(.fileNotFound)
      }
    }
    var lastRejection = StatusWord.other(0)
    var lastReadFailure: BinaryReadFailure?
    for location in slot.locations {
      do {
        if location.directory != .pkcs15Application || !canReadSelectedApplication {
          try navigate(to: location.directory)
        }
        return try readSelectedFile(location.file, mode: .certificate)
      } catch CardOperationError.selectRejected(let status) {
        lastRejection = status
      } catch CardOperationError.readFailed(let failure) where failure.permitsCertificateFallback {
        lastReadFailure = failure
      }
    }
    if slot == .authentication || slot == .qualifiedSignature,
      lastRejection == .fileNotFound,
      referenceMemo.resolved == .estonian2025
        || (referenceMemo.resolved == nil && (try? resolveCredentialReferences()) == .estonian2025)
    {
      return try readEstonian2025Certificate(slot)
    }
    if let lastReadFailure {
      throw CardOperationError.readFailed(lastReadFailure)
    }
    throw CardOperationError.selectRejected(lastRejection)
  }
}

extension CommandApdu {
  /// A successful file read or a counter-only probe leaves the directory
  /// unchanged.
  ///
  /// Selecting any other directory, an unknown command or a
  /// failed read discards the evidence.
  internal func leavesPkcs15Selected(previouslySelected: Bool, status: StatusWord) -> Bool {
    if self == .selectApplication(.fineidApplication) { return status == .success }
    guard previouslySelected, isFileOrStatusRead else { return false }
    switch encoded.dropFirst().first {
    case Iso7816Values.insReadBinary, Iso7816Values.insGetData:
      return status == .success

    case Iso7816Values.insVerify:
      if case .pinIncorrect = status { return true }
      return status == .success

    case Iso7816Values.insSelect:
      return status == .success
        && (self == .selectElementaryFile(.authCertificate)
          || self == .selectElementaryFile(.signatureCertificate)
          || self == .selectElementaryFile(.secondSignatureCertificate)
          || self == .selectElementaryFile(.tokenInfo))

    default:
      return false
    }
  }
}

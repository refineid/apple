// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Estonian eID (EstEID 2025 and EstEID 2018 / 2018 v2) selection,
/// certificate discovery, and document-number reads split from `CardOperations.swift`.
extension CardOperations {
  /// An absent file or an unsupported SELECT form permits a different
  /// encoding (ID1 Developer Guide 2025, SELECT FILE).
  private static func permitsEstonianAlternative(_ status: StatusWord) -> Bool {
    switch status {
    case .fileNotFound, .wrongLength, .wrongParametersP1P2,
      .other(Iso7816Values.swIncorrectParameters), .other(Iso7816Values.swInconsistentLc):
      true
    default:
      false
    }
  }

  /// Selects the EstEID 2018 IAS-ECC root application (Cosmo v8 or Cosmo X)
  /// and records `.estonian2018` in the session memo.
  public func selectEstonian2018Application() throws {
    let candidates: [ApplicationIdentifier] =
      referenceMemo.estonian2018Aid.map { [$0] } ?? [
        .estonian2018Application,
        .estonian2018V2Application,
      ]
    for aid in candidates {
      let response = try transmit(.selectApplication(aid))
      if response.statusWord == .success {
        referenceMemo.resolved = .estonian2018
        referenceMemo.estonian2018Aid = aid
        return
      }
      guard response.statusWord == .fileNotFound else {
        throw CardOperationError.selectRejected(response.statusWord)
      }
    }
    throw CardOperationError.selectRejected(.fileNotFound)
  }

  /// Reads both the chip-level security serial and the printed card/document
  /// number in one session.
  ///
  /// FINEID cards derive their printed serial from `EF.TokenInfo`; EstEID 2025
  /// keeps its full binary chip serial in `EF.TokenInfo` and reads its printed
  /// document number from `DF.DD / EF.5007`; EstEID 2018 reads its validated
  /// document number from `MF / EF.D003` (with `DF.5000 / EF.5007` fallback).
  public func readCardIdentitySerials() throws -> CardIdentitySerials {
    referenceMemo.observedChip = nil
    defer { referenceMemo.setupChip = nil }
    let serials = try identitySerials()
    referenceMemo.observedChip = serials.chipSerial
    return serials
  }

  private func identitySerials() throws -> CardIdentitySerials {
    if referenceMemo.resolved == .estonian2018 {
      let documentNumber = try readEstonian2018DocumentNumber()
      return CardIdentitySerials(
        chipSerial: ChipSerial(documentNumber: documentNumber),
        printedSerial: PrintedSerial(documentNumber: documentNumber)
      )
    }
    let numbering = try resolveCredentialReferences()
    if numbering == .citizen, channelPin == nil, channel is SecureMessagingChannel,
      !canReadSelectedApplication
    {
      // A signing search can finish in DF.ESIGN even when no leaf exists.
      try selectPkcs15Application()
    }
    let chipSerial: ChipSerial
    if numbering == .citizen, channelPin == nil, channel is SecureMessagingChannel,
      referenceMemo.activatedNumbering == .citizen,
      referenceMemo.certificates[.authentication] != nil, canReadSelectedApplication
    {
      chipSerial = try referenceMemo.setupChip ?? readTokenInfoChipSerial(for: .citizenSetup)
    } else {
      chipSerial = try readChipSerial()
    }
    if numbering == .estonian2025 {
      let documentNumber = try readEstonian2025DocumentNumber()
      return CardIdentitySerials(
        chipSerial: chipSerial,
        printedSerial: PrintedSerial(documentNumber: documentNumber)
      )
    }
    guard let printed = PrintedSerial(chipSerial: chipSerial) else {
      throw CardOperationError.tokenInfoMalformed
    }
    return CardIdentitySerials(chipSerial: chipSerial, printedSerial: printed)
  }

  /// Selects the EstEID 2018 root main file (`00 A4 00 0C`), falling back
  /// to explicit `3F00` and IAS-ECC AID selection.
  internal func selectEstonian2018Root() throws {
    if try selectEstonianFileVariant(.selectMainFileNoData()) { return }
    let byFid = CommandApdu.selectFile(.mainFile, selectionP1: Iso7816Values.selectByFileIdP1)
    if try selectEstonianFileVariant(byFid) { return }
    try selectEstonian2018Application()
  }

  private func selectEstonianFileVariant(_ command: CommandApdu) throws -> Bool {
    let response = try transmit(command)
    if response.statusWord == .success { return true }
    guard Self.permitsEstonianAlternative(response.statusWord) else {
      throw CardOperationError.selectRejected(response.statusWord)
    }
    return false
  }

  internal func selectEstonianElementaryFile(_ file: FileIdentifier) throws {
    let first = try transmit(.selectElementaryFile(file)).statusWord
    if first == .success { return }
    guard Self.permitsEstonianAlternative(first) else {
      throw CardOperationError.selectRejected(first)
    }
    let alternative = try transmit(
      .selectFile(file, selectionP1: Iso7816Values.selectByFileIdP1)
    ).statusWord
    if alternative == .success { return }
    // A missing file stays missing if the alternate encoding is not
    // supported. A refusal to access the file is always authoritative.
    if first == .fileNotFound, Self.permitsEstonianAlternative(alternative) {
      throw CardOperationError.selectRejected(.fileNotFound)
    }
    throw CardOperationError.selectRejected(alternative)
  }

  /// Selects a child directory (`00 A4 01 0C 02 <DF>`) under the current DF.
  internal func selectChildDirectory(_ directory: FileIdentifier) throws {
    let response = try transmit(
      .selectFile(directory, selectionP1: Iso7816Values.selectChildDfP1)
    )
    guard response.statusWord == .success else {
      throw CardOperationError.selectRejected(response.statusWord)
    }
  }

  /// Discover EstEID 2025 certificate paths, key references and EF.AOD.
  ///
  /// Missing EF.OD permits the profile defaults. A directory explicitly
  /// named by EF.OD must be read successfully before recording any part
  /// of this observation.
  internal func discoverEstonian2025Directory() throws {
    guard !referenceMemo.completedDirectoryDiscovery else { return }
    let odf: Data
    do {
      odf = try readElementaryFile(.objectDirectory, expectedLength: nil)
    } catch CardOperationError.selectRejected(.fileNotFound) {
      return
    }
    let locations = Pkcs15Directory.locations(fromObjectDirectory: odf)
    let certificates: [Pkcs15Directory.Certificate] =
      try locations.certificates.map { file in
        let data = try readElementaryFile(file, expectedLength: nil)
        return Pkcs15Directory.certificates(fromDirectory: data)
      } ?? []
    let keys: [Pkcs15Directory.PrivateKey] =
      try locations.privateKeys.map { file in
        let data = try readElementaryFile(file, expectedLength: nil)
        return Pkcs15Directory.privateKeys(fromDirectory: data)
      } ?? []
    let paired = Pkcs15Inventory.pair(certificates: certificates, keys: keys)
    referenceMemo.discoveredAodFile = locations.authObjects
    recordDiscoveredEntries(paired, keys: keys)
    referenceMemo.completedDirectoryDiscovery = true
  }

  /// Keep an EstEID 2025 read in the PKCS#15 application.
  ///
  /// Restore the application once before returning the result. If the
  /// operation failed, preserve that error even if restoration fails.
  internal func withEstonian2025Application<Result>(
    _ read: () throws -> Result
  ) throws -> Result {
    try selectPkcs15Application()
    let result: Result
    do {
      result = try read()
    } catch {
      try? selectPkcs15Application()
      throw error
    }
    try selectPkcs15Application()
    return result
  }

  /// Reads an EstEID 2025 certificate via its discovered PKCS#15 path, falling
  /// back to the documented default `ADF1:3411` / `ADF2:3421` paths (and for
  /// qualified signatures, selecting `"QSCD Application"` by AID + `EF.3421`),
  /// and restores the eID application directory before returning.
  internal func readEstonian2025Certificate(_ slot: CertificateSlot) throws -> Data {
    try withEstonian2025Application {
      try discoverEstonian2025Directory()
      let defaultPath: [FileIdentifier] =
        slot == .authentication
        ? [.estonianAwpDirectory, .estonian2025AuthCertificate]
        : [.estonianQscdDirectory, .estonian2025SignatureCertificate]
      let path = referenceMemo.discoveredCertificatePaths[slot] ?? defaultPath
      do {
        return try readSingleDerObject(atPath: path)
      } catch CardOperationError.selectRejected(let status)
        where slot == .qualifiedSignature && Self.permitsEstonianAlternative(status)
      {
        return try readQscdCertificate()
      } catch CardOperationError.readFailed(.emptyFile) where slot == .qualifiedSignature {
        return try readQscdCertificate()
      }
    }
  }

  private func readQscdCertificate() throws -> Data {
    let selected = try transmit(.selectApplication(.estonianQscdApplication))
    guard selected.statusWord == .success else {
      throw CardOperationError.selectRejected(selected.statusWord)
    }
    return try readSingleDerObject(atPath: [.estonian2025SignatureCertificate])
  }

  /// Reads an EstEID 2018 certificate from `MF / ADF1 / 3401(3402)` or
  /// `MF / ADF2 / 341F(341E)`.
  internal func readEstonian2018Certificate(_ slot: CertificateSlot) throws -> Data {
    let directory: FileIdentifier
    let files: [FileIdentifier]
    switch slot {
    case .authentication:
      directory = .estonianAwpDirectory
      files = [.estonian2018AuthCertificate, .estonian2018SecondAuthCertificate]
    case .qualifiedSignature:
      directory = .estonianQscdDirectory
      files = [.estonian2018SignatureCertificate, .estonian2018SecondSignatureCertificate]
    case .issuing, .root, .secondAuthentication, .secondQualifiedSignature:
      throw CardOperationError.selectRejected(.fileNotFound)
    }
    var missing: CardOperationError = .selectRejected(.fileNotFound)
    for file in files {
      try selectEstonian2018Root()
      try selectChildDirectory(directory)
      do {
        return try readSingleDerObject(atPath: [file])
      } catch CardOperationError.selectRejected(.fileNotFound) {
        missing = .selectRejected(.fileNotFound)
      } catch CardOperationError.readFailed(.emptyFile) {
        missing = .readFailed(.emptyFile)
      }
    }
    throw missing
  }

  /// Selects `path` inside the currently active eID application, trying
  /// path-from-MF (`00 A4 08 0C`) first and stepping DF-by-DF as fallback.
  internal func selectPath(_ path: [FileIdentifier]) throws {
    guard
      let file = path.last,
      path.count <= Pkcs15Directory.maximumPathDepth
    else {
      throw CardOperationError.selectRejected(.fileNotFound)
    }
    if path.count > 1, let byPath = CommandApdu.selectByPath(path),
      try selectEstonianFileVariant(byPath)
    {
      return
    }
    for directory in path.dropLast() {
      try selectChildDirectory(directory)
    }
    try selectEstonianElementaryFile(file)
  }

  private func recordDiscoveredEntries(
    _ entries: [Pkcs15Inventory.Entry],
    keys: [Pkcs15Directory.PrivateKey]
  ) {
    for entry in entries {
      if let key = entry.key {
        if key.usage.contains(.nonRepudiation) {
          referenceMemo.discoveredCertificatePaths[.qualifiedSignature] = entry.certificate.path
          if let ref = key.keyReference {
            referenceMemo.discoveredKeyReferences[.qualifiedSignature] = ref
          }
        } else if key.usage.contains(.sign) {
          referenceMemo.discoveredCertificatePaths[.authentication] = entry.certificate.path
          if let ref = key.keyReference {
            referenceMemo.discoveredKeyReferences[.authentication] = ref
          }
        }
      }
    }
    for key in keys {
      if key.usage.contains(.nonRepudiation),
        referenceMemo.discoveredKeyReferences[.qualifiedSignature] == nil,
        let ref = key.keyReference
      {
        referenceMemo.discoveredKeyReferences[.qualifiedSignature] = ref
      } else if key.usage.contains(.sign),
        referenceMemo.discoveredKeyReferences[.authentication] == nil,
        let ref = key.keyReference
      {
        referenceMemo.discoveredKeyReferences[.authentication] = ref
      }
    }
  }

  /// Selects a multi-segment path inside the active eID application and reads
  /// one DER object.
  private func readSingleDerObject(atPath path: [FileIdentifier]) throws -> Data {
    try selectPath(path)
    var assembler = BinaryReadAssembler(
      mode: .singleDerObject,
      chunkLength: channel.readChunkLength
    )
    return try drive(&assembler)
  }
}

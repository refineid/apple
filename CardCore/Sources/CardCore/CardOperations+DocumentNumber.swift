// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A document number may name an identity only after its complete file is validated.
extension CardOperations {
  /// Reads the plain-ASCII PD7 document number from `DF.DD / EF.5007` inside
  /// the EstEID 2025 eID application and leaves the eID application selected.
  public func readEstonian2025DocumentNumber() throws -> DocumentNumber {
    try withEstonian2025Application {
      try selectPath([.estonianDocumentDataDirectory, .estonianDocumentNumberPlain])
      let raw = try readPlainDocumentNumberBytes()
      guard let documentNumber = DocumentNumber(asciiBytes: raw) else {
        throw CardOperationError.tokenInfoMalformed
      }
      return documentNumber
    }
  }

  /// Reads the plain-ASCII `EF.5007` document number, confirming EOF after
  /// short `9000` chunks so a tenth byte hidden behind a capped read is
  /// rejected, and falling back to an exact 9-byte read plus 1-byte EOF probe
  /// when secure messaging refuses over-length `Le` values with empty `6282`.
  private func readPlainDocumentNumberBytes() throws -> Data {
    do {
      let confirmed = try readBinaryConfirmed(
        expectedLength: DocumentNumber.probeReadCap, endRequirement: .explicitStatus)
      guard confirmed.end == .confirmed else {
        throw CardOperationError.tokenInfoMalformed
      }
      return confirmed.bytes
    } catch CardOperationError.readFailed(.emptyFile) {
      return try readExactDocumentNumberAndConfirmEof()
    }
  }

  private func readExactDocumentNumberAndConfirmEof() throws -> Data {
    guard
      let start = ReadOffset(value: .zero),
      let exactLength = ExpectedResponseLength(count: DocumentNumber.characterCount),
      let trailingOffset = ReadOffset(value: UInt16(DocumentNumber.characterCount)),
      let oneByte = ExpectedResponseLength(count: 1)
    else {
      throw CardOperationError.tokenInfoMalformed
    }
    let exact = try transmit(.readBinary(offset: start, expectedLength: exactLength))
    guard exact.statusWord == .success || exact.statusWord == .endOfFile else {
      throw CardOperationError.readFailed(.unexpectedStatus(exact.statusWord))
    }
    if exact.payload.isEmpty {
      throw CardOperationError.readFailed(.emptyFile)
    }
    guard exact.payload.count == DocumentNumber.characterCount else {
      throw CardOperationError.tokenInfoMalformed
    }
    let trailing = try transmit(.readBinary(offset: trailingOffset, expectedLength: oneByte))
    switch trailing.statusWord {
    case .endOfFile, .wrongParametersP1P2:
      guard trailing.payload.isEmpty else {
        throw CardOperationError.tokenInfoMalformed
      }
      return exact.payload

    case .success:
      throw CardOperationError.tokenInfoMalformed

    default:
      throw CardOperationError.readFailed(.unexpectedStatus(trailing.statusWord))
    }
  }

  /// Read EF.D003 as in ID1 Developer Guide 2025 section 9.1.1.
  ///
  /// The personal data directory also carries the number. Use it only
  /// for a missing EF, never to hide a refusal or a malformed identity.
  public func readEstonian2018DocumentNumber() throws -> DocumentNumber {
    try selectEstonian2018Root()
    do {
      try selectEstonianElementaryFile(.estonianDocumentNumberTlv)
    } catch CardOperationError.selectRejected(.fileNotFound) {
      try selectEstonian2018Root()
      try selectChildDirectory(.estonianLegacyPersonalDataDirectory)
      try selectEstonianElementaryFile(.estonianDocumentNumberPlain)
      let raw = try readPlainDocumentNumberBytes()
      guard let parsed = DocumentNumber(asciiBytes: raw) else {
        throw CardOperationError.tokenInfoMalformed
      }
      return parsed
    }
    // The entire object fits one transport chunk. Keep the current
    // transport's read size and confirm a short success at the next offset.
    let read = try readBinaryConfirmed(
      expectedLength: channel.readChunkLength.count, endRequirement: .explicitStatus)
    guard read.end == .confirmed, let parsed = DocumentNumber(tlvBytes: read.bytes) else {
      throw CardOperationError.tokenInfoMalformed
    }
    return parsed
  }
}

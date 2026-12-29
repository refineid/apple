// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A document number may name an identity only after its complete file is validated.
extension CardOperations {
  /// Fixed encodings of the printed identifier.
  private enum DocumentFile {
    case d003
    case pd7

    var byteCount: Int {
      switch self {
      case .d003:
        DocumentNumber.tlvByteCount
      case .pd7:
        DocumentNumber.characterCount
      }
    }

    func validated(_ bytes: Data) -> DocumentNumber? {
      switch self {
      case .d003:
        DocumentNumber(tlvBytes: bytes)
      case .pd7:
        DocumentNumber(asciiBytes: bytes)
      }
    }
  }

  /// Reads the plain-ASCII PD7 document number from `DF.DD / EF.5007` inside
  /// the EstEID 2025 eID application and leaves the eID application selected.
  public func readEstonian2025DocumentNumber() throws -> DocumentNumber {
    try withEstonian2025Application {
      try selectPath([.estonianDocumentDataDirectory, .estonianDocumentNumberPlain])
      return try readDocumentNumber(.pd7)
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
      return try readDocumentNumber(.pd7)
    }
    return try readDocumentNumber(.d003)
  }

  /// Read and validate a single selected file, including its boundary.
  ///
  /// Probe PD7 one byte past its expected length. Preserve EF.D003's
  /// transport-sized request (ID1 section 9.1.1). On two empty EOF
  /// responses, try the exact width and independently confirm its end.
  private func readDocumentNumber(_ file: DocumentFile) throws -> DocumentNumber {
    let count = file == .pd7 ? DocumentNumber.probeReadCap : channel.readChunkLength.count
    let bytes: Data
    do {
      let read = try readBinaryConfirmed(expectedLength: count, endRequirement: .explicitStatus)
      guard read.end == .confirmed else { throw CardOperationError.tokenInfoMalformed }
      bytes = read.bytes
    } catch CardOperationError.readFailed(.emptyFile) {
      bytes = try readExactDocumentNumberAndConfirmEof(file)
    }
    guard let parsed = file.validated(bytes) else { throw CardOperationError.tokenInfoMalformed }
    return parsed
  }

  private func readExactDocumentNumberAndConfirmEof(_ file: DocumentFile) throws -> Data {
    guard
      let start = ReadOffset(value: .zero),
      let exactLength = ExpectedResponseLength(count: file.byteCount),
      let trailingOffset = ReadOffset(value: UInt16(file.byteCount)),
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
    guard exact.payload.count == file.byteCount else {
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
}

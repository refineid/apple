// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Confirmed-EOF binary reads, mirroring `refineid-pkcs15` confirmed reads.
extension CardOperations {
  /// Fixed identity fields require the card to report an end, even
  /// if an ordinary directory reader would accept an empty success.
  internal enum EndRequirement {
    case emptyOrStatus
    case explicitStatus
  }

  /// Reads the currently selected elementary file to EOF, confirming
  /// end-of-file with a follow-up probe whenever a short `9000` chunk arrives.
  public func readBinaryConfirmed(
    expectedLength: Int? = nil
  ) throws -> ConfirmedBinaryRead {
    try readBinaryConfirmed(expectedLength: expectedLength, endRequirement: .emptyOrStatus)
  }

  internal func readBinaryConfirmed(
    expectedLength: Int?, endRequirement: EndRequirement
  ) throws -> ConfirmedBinaryRead {
    let cap: Int =
      if let expectedLength, expectedLength >= 1 {
        min(expectedLength, BinaryReadAssembler.maximumTotalLength)
      } else {
        BinaryReadAssembler.maximumTotalLength
      }
    var collected = Data()
    let chunkSize = channel.readChunkLength.count

    while collected.count < cap {
      let remaining = cap - collected.count
      let (response, effectiveWant) = try readConfirmedChunk(
        at: collected.count,
        want: min(remaining, chunkSize),
        remaining: remaining
      )
      if response.statusWord == .wrongParametersP1P2, !collected.isEmpty {
        return ConfirmedBinaryRead(bytes: collected, end: .confirmed)
      }
      if response.payload.isEmpty {
        if response.statusWord == .success, endRequirement == .explicitStatus {
          return ConfirmedBinaryRead(bytes: collected, end: .incomplete)
        }
        guard !collected.isEmpty else {
          throw CardOperationError.readFailed(.emptyFile)
        }
        return ConfirmedBinaryRead(bytes: collected, end: .confirmed)
      }
      collected.append(response.payload)
      if response.statusWord == .endOfFile {
        return ConfirmedBinaryRead(bytes: collected, end: .confirmed)
      }
      if response.payload.count < effectiveWant {
        let end = try probeNextOffsetForEndOfFile(at: collected.count, requirement: endRequirement)
        return ConfirmedBinaryRead(bytes: collected, end: end)
      }
    }
    return ConfirmedBinaryRead(bytes: collected, end: .incomplete)
  }

  private func readConfirmedChunk(
    at offset: Int,
    want: Int,
    remaining: Int
  ) throws -> (response: ResponseApdu, effectiveWant: Int) {
    guard
      let offsetUInt16 = UInt16(exactly: offset),
      let readOffset = ReadOffset(value: offsetUInt16),
      let expected = ExpectedResponseLength(count: want)
    else {
      throw CardOperationError.readFailed(.objectTooLarge)
    }
    var response = try transmit(.readBinary(offset: readOffset, expectedLength: expected))
    var effectiveWant = want
    if response.statusWord == .endOfFile,
      response.payload.isEmpty,
      offset == 0,
      want < ExpectedResponseLength.maximum,
      let maxExpected = ExpectedResponseLength(count: ExpectedResponseLength.maximum)
    {
      effectiveWant = min(ExpectedResponseLength.maximum, remaining)
      response = try transmit(.readBinary(offset: readOffset, expectedLength: maxExpected))
    }
    guard
      response.statusWord == .success
        || response.statusWord == .endOfFile
        || (response.statusWord == .wrongParametersP1P2 && offset > 0 && response.payload.isEmpty)
    else {
      throw CardOperationError.readFailed(.unexpectedStatus(response.statusWord))
    }
    guard response.payload.count <= effectiveWant else {
      throw CardOperationError.readFailed(.oversizedChunk)
    }
    return (response, effectiveWant)
  }

  /// Probes one byte at `offset` to distinguish true EOF from a card-capped
  /// short `9000` chunk.
  private func probeNextOffsetForEndOfFile(
    at offset: Int, requirement: EndRequirement
  ) throws -> ConfirmedBinaryRead.FileEnd {
    guard
      let offsetUInt16 = UInt16(exactly: offset),
      let readOffset = ReadOffset(value: offsetUInt16),
      let oneByte = ExpectedResponseLength(count: 1)
    else {
      return .incomplete
    }
    var probe = try transmit(.readBinary(offset: readOffset, expectedLength: oneByte))
    if probe.statusWord == .endOfFile,
      probe.payload.isEmpty,
      let maxExpected = ExpectedResponseLength(count: ExpectedResponseLength.maximum)
    {
      probe = try transmit(.readBinary(offset: readOffset, expectedLength: maxExpected))
    }
    switch probe.statusWord {
    case .endOfFile, .wrongParametersP1P2:
      return probe.payload.isEmpty ? .confirmed : .incomplete
    case .success:
      return requirement == .emptyOrStatus && probe.payload.isEmpty ? .confirmed : .incomplete

    default:
      throw CardOperationError.readFailed(.unexpectedStatus(probe.statusWord))
    }
  }
}

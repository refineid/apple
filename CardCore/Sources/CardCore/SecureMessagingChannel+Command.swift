// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The command-side plumbing of the secure-messaging envelope: splitting
/// the plain APDU, READ BINARY fragmentation, the Le data object, and the
/// ISO 7816-4 padding both directions share.
extension SecureMessagingChannel {
  /// The pieces of a plain command that secure messaging protects
  /// separately: the header (already carrying the secure-messaging class
  /// bits, because the MAC covers it in that form), the data field, and Le.
  internal struct PlainCommandParts {
    /// The four header bytes, class byte already marked.
    internal let header: Data

    /// The command data field, empty when the command carries none.
    internal let data: Data

    /// The enclosed command's Le, nil when it expects no response data.
    internal let expectedLength: UInt8?

    /// Whether the original instruction byte selects DO'85' rather than
    /// DO'87' for its encrypted command data.
    internal let hasOddInstruction: Bool
  }

  /// Two short Case 2 READ BINARY wire commands covering one overlong span.
  internal struct ReadFragmentPair: Equatable {
    internal let first: Data
    internal let second: Data
  }

  /// Splits a plain short-form command and marks its class byte.
  ///
  /// Extended-length APDUs are refused rather than mis-parsed; nothing in
  /// this driver builds one.
  internal static func commandParts(of plain: Data) throws -> PlainCommandParts {
    let bytes = Array(plain)
    guard bytes.count >= Self.headerLength else { throw Failure.malformedCommand }
    var header = Data(bytes.prefix(Self.headerLength))
    header[header.startIndex] |= PaceValues.classSecureMessagingBit
    let hasOddInstruction = !bytes[Self.instructionByteIndex].isMultiple(
      of: Self.evenInstructionRemainder)
    if bytes.count == Self.headerLength {
      return PlainCommandParts(
        header: header,
        data: Data(),
        expectedLength: nil,
        hasOddInstruction: hasOddInstruction
      )
    }
    if bytes.count == Self.headerLength + 1 {
      return PlainCommandParts(
        header: header,
        data: Data(),
        expectedLength: bytes[Self.headerLength],
        hasOddInstruction: hasOddInstruction
      )
    }
    let dataStart = Self.headerLength + 1
    let dataLength = Int(bytes[Self.headerLength])
    guard dataLength > 0, bytes.count >= dataStart + dataLength else {
      throw Failure.malformedCommand
    }
    let data = Data(bytes[dataStart..<dataStart + dataLength])
    if bytes.count == dataStart + dataLength {
      return PlainCommandParts(
        header: header,
        data: data,
        expectedLength: nil,
        hasOddInstruction: hasOddInstruction
      )
    }
    guard bytes.count == dataStart + dataLength + 1 else {
      throw Failure.malformedCommand
    }
    return PlainCommandParts(
      header: header,
      data: data,
      expectedLength: bytes[dataStart + dataLength],
      hasOddInstruction: hasOddInstruction
    )
  }

  /// ISO 7816-4 padding method 2: append `80`, then `00` to the block
  /// boundary.
  ///
  /// Padding is unconditional, so an already-aligned buffer gains a whole
  /// extra block. That is what makes stripping it unambiguous.
  internal static func padded(_ data: Data) -> Data {
    var buffer = data
    buffer.append(PaceValues.paddingMarkerByte)
    let remainder = buffer.count % AesCbc.blockSize
    if remainder != 0 {
      buffer.append(
        contentsOf: repeatElement(0, count: AesCbc.blockSize - remainder)
      )
    }
    return buffer
  }

  /// Strips ISO 7816-4 padding method 2, returning the input unchanged
  /// when it carries no marker.
  internal static func unpadded(_ data: Data) -> Data {
    let bytes = Array(data)
    var end = bytes.count
    while end > 0, bytes[end - 1] == 0 {
      end -= 1
    }
    guard end > 0, bytes[end - 1] == PaceValues.paddingMarkerByte else {
      return data
    }
    return Data(bytes[0..<(end - 1)])
  }

  /// Splits a Case 2 `READ BINARY` whose `Le` exceeds the single-response
  /// secure-messaging ceiling (`223` bytes, or `00h` for `256` bytes) into
  /// two wire reads covering the same span.
  ///
  /// Distinguishes ISO/IEC 7816-4 section 11.2.3 SFI addressing (bit 7 of P1
  /// set, 8-bit offset in P2, ceiling 255) from direct addressing (15-bit
  /// offset in P1-P2, ceiling 32767).
  internal static func splitProtectedRead(_ command: Data) throws -> ReadFragmentPair? {
    let case2Length = Self.headerLength + 1
    let classIndex = 0
    let parameter1Index = 2
    let parameter2Index = 3
    let expectedLengthIndex = 4
    guard
      command.count == case2Length,
      command[command.startIndex + Self.instructionByteIndex] == Iso7816Values.insReadBinary
    else {
      return nil
    }
    let expectedByte = command[command.startIndex + expectedLengthIndex]
    let total =
      expectedByte == Iso7816Values.expectedLengthMaximumEncoding
      ? ExpectedResponseLength.maximum
      : Int(expectedByte)
    let firstLength = ReadChunkLength.secureMessagingCeiling
    guard total > firstLength else { return nil }
    let classByte = command[command.startIndex + classIndex]
    let parameter1 = command[command.startIndex + parameter1Index]
    let parameter2 = command[command.startIndex + parameter2Index]
    let (secondP1, secondP2) = try advanceReadOffset(
      parameter1: parameter1,
      parameter2: parameter2,
      by: firstLength
    )
    guard
      let firstLe = UInt8(exactly: firstLength),
      let secondLe = UInt8(exactly: total - firstLength)
    else {
      throw Failure.malformedCommand
    }
    return ReadFragmentPair(
      first: Data([classByte, Iso7816Values.insReadBinary, parameter1, parameter2, firstLe]),
      second: Data([classByte, Iso7816Values.insReadBinary, secondP1, secondP2, secondLe])
    )
  }

  private static func advanceReadOffset(
    parameter1: UInt8,
    parameter2: UInt8,
    by delta: Int
  ) throws -> (UInt8, UInt8) {
    let isShortFileForm = parameter1 & TravelDocumentValues.readBinaryShortFileFlag != 0
    if isShortFileForm {
      let secondOffset = Int(parameter2) + delta
      guard let nextP2 = UInt8(exactly: secondOffset) else {
        throw Failure.malformedCommand
      }
      return (parameter1, nextP2)
    }
    let offset = (Int(parameter1) << Iso7816Values.byteShift) | Int(parameter2)
    let secondOffset = offset + delta
    guard
      let offsetUInt16 = UInt16(exactly: secondOffset),
      let direct = ReadOffset(value: offsetUInt16)
    else {
      throw Failure.malformedCommand
    }
    return (direct.p1Byte, direct.p2Byte)
  }

  /// DO'97' for the enclosed command's Le, or empty when it has none.
  internal func expectedLengthObject(for expectedLength: UInt8?) throws -> Data {
    guard let expectedLength else { return Data() }
    guard
      let object = DerTlvRecord.encoded(
        tag: PaceValues.expectedLengthTag,
        value: Data([expectedLength])
      )
    else {
      throw Failure.oversizedCommand
    }
    return object
  }

  /// Transmits a fragmented overlong `READ BINARY` pair and joins the payloads.
  internal func transmitFragmented(_ fragments: ReadFragmentPair) throws -> Data {
    let firstRaw = try transmitSingle(fragments.first)
    guard let first = ResponseApdu(raw: firstRaw) else {
      failed = true
      throw Failure.malformedResponse
    }
    guard
      first.statusWord == .success,
      first.payload.count == ReadChunkLength.secureMessagingCeiling
    else {
      return firstRaw
    }
    let secondRaw = try transmitSingle(fragments.second)
    guard let second = ResponseApdu(raw: secondRaw) else {
      failed = true
      throw Failure.malformedResponse
    }
    var joined = first.payload
    joined.append(second.payload)
    joined.append(secondRaw.suffix(ResponseApdu.statusWordLength))
    return joined
  }
}

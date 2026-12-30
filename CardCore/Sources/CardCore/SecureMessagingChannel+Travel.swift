// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension SecureMessagingChannel {
  internal static func frame(header: Data, body: Data, extendedLength: UInt16?) -> Data {
    var wrapped = header
    if extendedLength != nil {
      // ISO 7816-4 case 4E. Both the outer Lc and Le use extended form.
      wrapped.append(contentsOf: [0, 0, UInt8(body.count)])
      wrapped.append(body)
      wrapped.append(contentsOf: [0, 0])
      return wrapped
    }
    wrapped.append(UInt8(body.count))
    wrapped.append(body)
    wrapped.append(Iso7816Values.expectedLengthMaximumEncoding)
    return wrapped
  }

  /// Permit a bounded body read after an eMRTD image header was parsed.
  public func enableExtendedTravelImages() {
    extendedTravelImages = true
  }

  /// Only a protected length rejection can authorize a short read at the same offset.
  internal func readTravelImage(
    file: ShortFileIdentifier, offset: Int, length: Int
  ) throws -> Data? {
    guard extendedTravelImages, file == .encodedFace || file == .displayedSignature,
      length > ExpectedResponseLength.maximum
    else { return nil }
    guard let start = UInt8(exactly: offset), let count = UInt16(exactly: length),
      length <= ReadOffset.maximumAddressableLength - offset
    else { throw Failure.malformedCommand }
    let header = Data([
      Iso7816Values.classInterindustry, Iso7816Values.insReadBinary,
      TravelDocumentValues.readBinaryShortFileFlag | file.value, start,
    ])
    let bytes = try readExtended(header, count: count)
    if bytes == nil { extendedTravelImages = false }
    return bytes
  }

  /// A certificate always starts at offset zero in the selected file.
  internal func readSelectedCertificate(count: UInt16) throws -> Data? {
    guard count > ExpectedResponseLength.maximum,
      Int(count) <= ReadOffset.maximumAddressableLength
    else { throw Failure.malformedCommand }
    let header = Data([Iso7816Values.classInterindustry, Iso7816Values.insReadBinary, 0, 0])
    return try readExtended(header, count: count)
  }

  /// A length refusal applies only to the application that returned it.
  private func readExtended(_ header: Data, count: UInt16) throws -> Data? {
    let reply = try exchange(header, extendedLength: count)
    guard let last = reply.last, let first = reply.dropLast().last else {
      throw Failure.malformedResponse
    }
    let status = StatusWord(sw1: first, sw2: last)
    let bytes = reply.dropLast(ResponseApdu.statusWordLength)
    switch status {
    case .wrongLength, .wrongExpectedLength:
      if bytes.isEmpty { return nil }
    case .success, .endOfFile:
      if bytes.count == Int(count) { return Data(bytes) }
    default:
      break
    }
    failed = true
    throw Failure.malformedResponse
  }

  internal func lengthObject(
    _ parts: PlainCommandParts, extendedLength: UInt16?
  ) throws -> Data {
    guard let extendedLength else { return try expectedLengthObject(for: parts.expectedLength) }
    guard parts.header[Self.instructionByteIndex] == Iso7816Values.insReadBinary,
      parts.data.isEmpty, parts.expectedLength == nil,
      let object = DerTlvRecord.encoded(
        tag: PaceValues.expectedLengthTag,
        value: Data([
          UInt8(extendedLength >> Iso7816Values.byteShift),
          UInt8(extendedLength & Iso7816Values.lowByteMask),
        ])
      )
    else { throw Failure.malformedCommand }
    return object
  }
}

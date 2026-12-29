// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

extension BinaryReadAssemblerTests {
  @Test
  internal func protectedAuthenticationCertificateTakesFiveReads() {
    var read = BinaryReadAssembler(mode: .certificate, chunkLength: .secureMessaged)
    let header = derChunk(declaredLength: 1_066, count: 223)
    #expect(read.nextStep == .transmit(expectedRead("0000DF")))
    read.accept(response(payloadHex: header))
    for offset in [223, 446, 669] {
      #expect(read.nextStep == .transmit(expectedRead(offset: offset, expectedLength: 223)))
      read.accept(response(payloadHex: String(repeating: "CD", count: 223)))
    }
    #expect(read.nextStep == .transmit(expectedRead(offset: 892, expectedLength: 174)))
    read.accept(response(payloadHex: String(repeating: "CD", count: 174)))
    #expect(read.nextStep == .complete(WireHex.data(header + String(repeating: "CD", count: 843))))
  }

  @Test
  internal func aRequestedLengthCannotTruncateACertificate() {
    var read = BinaryReadAssembler(
      mode: .certificate, expectedLength: 223, chunkLength: .secureMessaged)
    read.accept(response(payloadHex: derChunk(declaredLength: 1_066, count: 223)))
    #expect(read.nextStep == .transmit(expectedRead(offset: 223, expectedLength: 223)))
  }

  @Test(arguments: ["6700", "6C80", "6282", "9000"])
  internal func certificateHeaderRefusalFallsBackOnlyOnce(status: String) throws {
    var read = BinaryReadAssembler(mode: .certificate, chunkLength: .secureMessaged)
    let refusal = try #require(ResponseApdu(raw: WireHex.data(status)))
    read.accept(refusal)
    #expect(read.nextStep == .transmit(expectedRead("000080")))
    var rejected = read
    rejected.accept(refusal)
    guard case .failed = rejected.nextStep else {
      Issue.record("A second refusal must terminate the read")
      return
    }
    read.accept(response(payloadHex: derChunk(declaredLength: 300)))
    #expect(read.nextStep == .transmit(expectedRead("008080")))
    read.accept(response(payloadHex: String(repeating: "CD", count: 128)))
    #expect(read.nextStep == .transmit(expectedRead(offset: 256, expectedLength: 44)))
  }

  @Test
  internal func emptyCertificateAfterLengthRetry() throws {
    let empty = try #require(ResponseApdu(raw: WireHex.data("6282")))
    for size in [ReadChunkLength.plain, .secureMessaged] {
      var read = BinaryReadAssembler(mode: .certificate, chunkLength: size)
      read.accept(empty)
      guard case .transmit = read.nextStep else {
        Issue.record("Expected one retry at the same offset")
        continue
      }
      read.accept(empty)
      #expect(read.nextStep == .failed(.emptyFile))
    }
  }

  @Test
  internal func protectedCertificateRequiresValidHeaderAndAccess() throws {
    var read = BinaryReadAssembler(mode: .certificate, chunkLength: .secureMessaged)
    var denied = read
    read.accept(response(payloadHex: "308201"))
    #expect(read.nextStep == .failed(.truncatedObject))
    let refusal = try #require(ResponseApdu(raw: WireHex.data("6982")))
    denied.accept(refusal)
    #expect(denied.nextStep == .failed(.unexpectedStatus(refusal.statusWord)))
  }

  internal func derChunk(declaredLength: Int) -> String {
    derChunk(declaredLength: declaredLength, count: ReadChunkLength.plain.count)
  }

  private func derChunk(declaredLength: Int, count: Int) -> String {
    let headerLength = 4
    let contentLength = declaredLength - headerLength
    let header = String(format: "3082%04X", contentLength)
    return header
      + String(
        repeating: "AB",
        count: count - headerLength
      )
  }

  internal func response(payloadHex: String) -> ResponseApdu {
    guard let response = ResponseApdu(raw: WireHex.data(payloadHex + "9000")) else {
      preconditionFailure("invalid response vector")
    }
    return response
  }

  internal func expectedRead(offset: Int, expectedLength: Int) -> CommandApdu {
    guard
      let readOffset = ReadOffset(value: UInt16(offset)),
      let length = ExpectedResponseLength(count: expectedLength)
    else {
      preconditionFailure("invalid expected-read vector")
    }
    return CommandApdu.readBinary(offset: readOffset, expectedLength: length)
  }

  internal func expectedRead(_ offsetAndLengthHex: String) -> CommandApdu {
    let lengthDigits = 2
    let radix = 16
    guard
      let offset = Int(offsetAndLengthHex.dropLast(lengthDigits), radix: radix),
      let length = Int(offsetAndLengthHex.suffix(lengthDigits), radix: radix)
    else {
      preconditionFailure("invalid expected-read vector")
    }
    return expectedRead(
      offset: offset,
      expectedLength: length == 0 ? ExpectedResponseLength.maximum : length)
  }
}

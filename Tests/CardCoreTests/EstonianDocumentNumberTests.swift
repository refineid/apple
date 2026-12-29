// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Estonian document-number parsing, `BinaryReadAssembler` empty-EOF retry,
/// three-try `Pin1Retention` / `PinAdmission`, ATR hints, `PrimedIdentity`
/// serialization, and Estonian X.509 `DistinguishedName` tests.
@Suite
internal struct EstonianDocumentNumberTests {
  private static let estonianAllowance = EstonianEidValues.pinRetryLimit
  private static let belowFloorAttempts = EstonianEidValues.pinRetryLimit - 1
  private static let lastTryAttempts: UInt8 = 1

  @Test
  internal func documentNumberParsesValidAsciiAndTlvForms() throws {
    let docBytes = Data(EstonianEidTestFixture.syntheticDocNumber2025.utf8)
    let ascii = try #require(DocumentNumber(asciiBytes: docBytes))
    #expect(ascii.value == EstonianEidTestFixture.syntheticDocNumber2025)

    // ID1 Developer Guide section 6.1, both EF.D003 encodings.
    for header in [WireHex.data("0409"), WireHex.data("5A09")] {
      let prefix = Data("reader".utf8)
      let slice = (prefix + header + docBytes).dropFirst(prefix.count)
      #expect(DocumentNumber(tlvBytes: slice) == ascii)
    }

    let printed = PrintedSerial(documentNumber: ascii)
    #expect(printed.value == EstonianEidTestFixture.syntheticDocNumber2025)
    #expect(TokenInstanceID(printedSerial: printed).value == "refineid-card-aa0000001")
  }

  @Test
  internal func documentNumberRejectsMalformedInputs() {
    let docBytes = Data(EstonianEidTestFixture.syntheticDocNumber2025.utf8)
    for header in [
      WireHex.data("0509"), WireHex.data("048109"), WireHex.data("5A80"),
      WireHex.data("0408"), WireHex.data("5A0A"), WireHex.data("7A09"),
    ] {
      #expect(DocumentNumber(tlvBytes: header + docBytes) == nil)
    }
    let complete = WireHex.data("5A09") + docBytes
    for end in complete.indices {
      #expect(DocumentNumber(tlvBytes: complete.prefix(end)) == nil)
    }
    #expect(DocumentNumber(tlvBytes: complete + Data([0])) == nil)
    #expect(DocumentNumber(tlvBytes: complete + complete) == nil)
    #expect(
      DocumentNumber(tlvBytes: WireHex.data("04000407") + docBytes.dropFirst().dropFirst()) == nil)
    #expect(DocumentNumber(tlvBytes: WireHex.data("0409") + Data("Aa0000001".utf8)) == nil)
    #expect(DocumentNumber(asciiBytes: Data("aa0000001".utf8)) == nil)
    #expect(DocumentNumber(asciiBytes: Data("AA000001".utf8)) == nil)
    #expect(DocumentNumber(asciiBytes: Data("A10000001".utf8)) == nil)
    #expect(DocumentNumber(asciiBytes: Data("AA00000010".utf8)) == nil)
  }

  @Test
  internal func binaryReadAssemblerRetriesOnceOnEmptyEndOfFile() throws {
    let docBytes = Data(EstonianEidTestFixture.syntheticDocNumber2025.utf8)
    var assembler = BinaryReadAssembler(
      mode: .toEndOfFile,
      expectedLength: DocumentNumber.probeReadCap
    )
    let firstRead = CommandApdu.readBinary(
      offset: try #require(ReadOffset(value: .zero)),
      expectedLength: try #require(ExpectedResponseLength(count: DocumentNumber.probeReadCap))
    )
    #expect(assembler.nextStep == .transmit(firstRead))
    assembler.accept(try EstonianEidTestFixture.responseApdu(Data(), status: .endOfFile))

    let retryRead = CommandApdu.readBinary(
      offset: try #require(ReadOffset(value: .zero)),
      expectedLength: try #require(ExpectedResponseLength(count: ExpectedResponseLength.maximum))
    )
    #expect(assembler.nextStep == .transmit(retryRead))
    assembler.accept(try EstonianEidTestFixture.responseApdu(docBytes, status: .success))
    #expect(assembler.nextStep == .complete(docBytes))
  }

  @Test
  internal func binaryReadAssemblerStopsOnSecondEmptyEndOfFile() throws {
    var assembler = BinaryReadAssembler(
      mode: .toEndOfFile,
      expectedLength: DocumentNumber.probeReadCap
    )
    assembler.accept(try EstonianEidTestFixture.responseApdu(Data(), status: .endOfFile))
    assembler.accept(try EstonianEidTestFixture.responseApdu(Data(), status: .endOfFile))
    #expect(assembler.nextStep == .failed(.emptyFile))
  }

  @Test
  internal func binaryReadAssemblerEnforcesCapOnRetryAndCompletesMidFileEof() throws {
    var capped = BinaryReadAssembler(
      mode: .toEndOfFile,
      expectedLength: DocumentNumber.probeReadCap
    )
    capped.accept(try EstonianEidTestFixture.responseApdu(Data(), status: .endOfFile))
    let oversized = Data(repeating: UInt8(ascii: "A"), count: DocumentNumber.probeReadCap + 1)
    capped.accept(try EstonianEidTestFixture.responseApdu(oversized, status: .success))
    #expect(capped.nextStep == .failed(.oversizedChunk))

    var midFile = BinaryReadAssembler(mode: .toEndOfFile, expectedLength: nil)
    let firstChunk = Data(repeating: UInt8(ascii: "B"), count: ReadChunkLength.plain.count)
    midFile.accept(try EstonianEidTestFixture.responseApdu(firstChunk, status: .success))
    midFile.accept(try EstonianEidTestFixture.responseApdu(Data(), status: .endOfFile))
    #expect(midFile.nextStep == .complete(firstChunk))
  }

  @Test
  internal func primedIdentityRoundTripsEstonian2025And2018Json() throws {
    let documentNumber = try #require(
      DocumentNumber(asciiBytes: Data(EstonianEidTestFixture.syntheticDocNumber2025.utf8))
    )
    let printed = PrintedSerial(documentNumber: documentNumber)
    let est2025Chip = try #require(ChipSerial(value: "0123456789ABCDEF"))
    let prime2025 = try #require(
      PrimedIdentity(
        can: EstonianEidTestFixture.syntheticCan,
        certificate: EstonianEidTestFixture.syntheticAuthCertDer,
        issuer: nil,
        chipSerial: est2025Chip,
        activationCheck: .passed,
        printedSerial: printed,
        cardNumbering: .estonian2025
      )
    )
    let decoded2025 = try JSONDecoder().decode(
      PrimedIdentity.self, from: JSONEncoder().encode(prime2025)
    )
    #expect(decoded2025 == prime2025)
    #expect(decoded2025.resolvedPrintedSerial == printed)

    let prime2018 = try #require(
      PrimedIdentity(
        can: EstonianEidTestFixture.syntheticCan,
        certificate: EstonianEidTestFixture.syntheticSignCertDer,
        issuer: nil,
        chipSerial: ChipSerial(documentNumber: documentNumber),
        activationCheck: .passed,
        printedSerial: printed,
        cardNumbering: .estonian2018
      )
    )
    let decoded2018 = try JSONDecoder().decode(
      PrimedIdentity.self, from: JSONEncoder().encode(prime2018)
    )
    #expect(decoded2018 == prime2018)
    #expect(decoded2018.resolvedPrintedSerial == printed)
  }

  @Test
  internal func threeTryPristineAllowanceControlsPin1RetentionAndAdmission() throws {
    let three = try #require(RetryCount(attemptsRemaining: Self.estonianAllowance))
    let two = try #require(RetryCount(attemptsRemaining: Self.belowFloorAttempts))
    let one = try #require(RetryCount(attemptsRemaining: Self.lastTryAttempts))

    #expect(three.isPristine(allowance: Self.estonianAllowance))
    #expect(!two.isPristine(allowance: Self.estonianAllowance))
    #expect(
      Pin1Retention.permitsHolding(after: .remaining(three), allowance: Self.estonianAllowance)
    )
    #expect(
      !Pin1Retention.permitsHolding(after: .remaining(two), allowance: Self.estonianAllowance)
    )
    #expect(
      PinAdmission(
        probe: .remaining(three),
        spending: .heldPin1,
        pristineAllowance: Self.estonianAllowance
      ) == .proceed
    )
    #expect(
      PinAdmission(
        probe: .remaining(two),
        spending: .heldPin1,
        pristineAllowance: Self.estonianAllowance
      ) == .heldPin1Unconfirmed
    )
    #expect(
      PinAdmission(
        probe: .remaining(two),
        spending: .entered,
        pristineAllowance: Self.estonianAllowance
      ) == .proceed
    )
    #expect(
      PinAdmission(
        probe: .remaining(one),
        spending: .heldPin1,
        pristineAllowance: Self.estonianAllowance
      ) == .retryFloor(.refuseLowAttempts)
    )
    #expect(
      PinAdmission(
        probe: .remaining(one),
        spending: .entered,
        pristineAllowance: Self.estonianAllowance
      ) == .retryFloor(.refuseLowAttempts)
    )
  }

  @Test("The complete EstEID 2018 history matches on both interfaces")
  internal func legacyCardHistories() throws {
    let prefix = Data("reader".utf8)
    for (contact, nfc) in [
      (CardAnswers.estonianV8, CardAnswers.estonianV8Contactless),
      (CardAnswers.estonianX, CardAnswers.estonianXContactless),
    ] {
      let answer = try #require(AnswerToReset(bytes: contact))
      let sliced = (prefix + nfc).dropFirst(prefix.count)
      #expect(AnswerToReset(bytes: sliced) == answer)
      #expect(answer.indicatesEstonian2018)
      #expect(AnswerToReset(bytes: nfc.dropLast()) == nil)
      #expect(AnswerToReset(bytes: nfc + prefix) == nil)
    }
    #expect(AnswerToReset(bytes: CardAnswers.estonianXAsPrinted) == nil)
    // Correct count but a damaged TCK.
    #expect(AnswerToReset(bytes: WireHex.data("3B8C80010012233F54654944320F9000A0")) == nil)
  }

  @Test("A country and issuer substring alone cannot select an Estonian application")
  internal func unrelatedHistories() throws {
    for frame in [
      CardAnswers.cosmoX, CardAnswers.thalesV51, CardAnswers.idMeContactless,
      // Valid T=0 framing, but incomplete, extended or inconsistent history.
      WireHex.data("3B06233F53654944"),
      WireHex.data("3B0C0012233F536549440F900000"),
      WireHex.data("3B0B0011233F536549440F9000"),
      WireHex.data("3B0C0012233F54654944320F6A82"),
    ] {
      let answer = try #require(AnswerToReset(bytes: frame))
      #expect(!answer.indicatesEstonian2018)
    }
  }

  @Test
  internal func distinguishedNameParsesEstonianCommaSeparatedCommonNames() throws {
    let estonianCert = try MockCardCertificate.makeCertificate(
      commonName: "DOE,JANE,39901019999"
    )
    #expect(DistinguishedName.holderLine(fromCertificate: estonianCert) == "DOE JANE")
    #expect(DistinguishedName.identifier(fromCertificate: estonianCert) == "39901019999")

    let multiWordCert = try MockCardCertificate.makeCertificate(
      commonName: "TAMM,MARI-LIIS ANNA,49902029998"
    )
    #expect(
      DistinguishedName.holderLine(fromCertificate: multiWordCert) == "TAMM MARI-LIIS ANNA"
    )
    #expect(DistinguishedName.identifier(fromCertificate: multiWordCert) == "49902029998")
  }
}

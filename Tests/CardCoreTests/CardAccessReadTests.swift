// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// The card must be in a known file-selection context before the read.
internal struct CardAccessReadTests {
  private typealias Fixture = CardAccessFixture

  private final class FailedSelection: CardChannel {
    var readChunkLength: ReadChunkLength { .plain }
    private(set) var attempts = 0

    func transmit(_: Data) throws -> Data {
      attempts += 1
      throw CardOperationError.exchangeUnanswered
    }
  }

  @Test(arguments: [true, false])
  internal func directSelectionRetriesAtTheRootOnlyAfterRefusal(_ direct: Bool) throws {
    let start = try #require(ReadOffset(value: .zero))
    let chunk = try #require(ExpectedResponseLength(count: ReadChunkLength.plain.count))
    var script: [(CommandApdu, ResponseApdu)] = []
    if !direct {
      let refusal = StatusWord.other(Iso7816Values.swIncorrectParameters)
      script.append((.selectElementaryFile(.cardAccess), .status(refusal)))
      script.append(
        (.selectFile(.mainFile, selectionP1: Iso7816Values.selectByFileIdP1), .selectedFile))
    }
    script.append((.selectElementaryFile(.cardAccess), .selectedFile))
    script.append(
      (
        .readBinary(offset: start, expectedLength: chunk),
        ResponseApdu(payload: Fixture.citizenCard, statusWord: .success)
      ))
    let channel = TypedScriptedChannel(exchanges: script)
    _ = try CardOperations(channel: channel).readRegisteredCardAccess()
    #expect(channel.isExhausted)
  }

  @Test("Diagnostics and login use the same file when root selection is refused or unnecessary")
  internal func selectedContext() throws {
    let start = try #require(ReadOffset(value: .zero))
    let chunk = try #require(ExpectedResponseLength(count: ReadChunkLength.plain.count))
    let read: [(CommandApdu, ResponseApdu)] = [
      (.selectElementaryFile(.cardAccess), .selectedFile),
      (
        .readBinary(offset: start, expectedLength: chunk),
        ResponseApdu(payload: Fixture.organizationCard, statusWord: .success)
      ),
    ]
    let select: (CommandApdu, ResponseApdu) = (
      .selectFile(.mainFile, selectionP1: Iso7816Values.selectByFileIdP1),
      ResponseApdu(payload: Data(), statusWord: .conditionsNotSatisfied)
    )
    for model in [CredentialReferenceSet.organization, .estonian2018] {
      let script = model == .organization ? [select] + read : read
      let reporting = TypedScriptedChannel(exchanges: script)
      let login = TypedScriptedChannel(exchanges: script)
      let file = try CardOperations(channel: reporting, numbering: model).readCardAccessFile()
      let access = try CardOperations(channel: login, numbering: model).readCardAccess()
      #expect(try CardAccess(file: file) == access)
      #expect(access.genericMappingSuite?.domain == .nistP384)
      #expect(reporting.isExhausted && login.isExhausted)
    }
  }

  @Test("A contact card can correct the first EF.CardAccess length after identity discovery")
  internal func correctedAccessLength() throws {
    let start = try #require(ReadOffset(value: .zero))
    let chunk = try #require(ExpectedResponseLength(count: ReadChunkLength.plain.count))
    let short = try #require(UInt8(exactly: Fixture.citizenCard.count))
    for suggestion in [short, .zero] {
      let count = suggestion == 0 ? ExpectedResponseLength.maximum : Int(suggestion)
      let corrected = try #require(ExpectedResponseLength(count: count))
      let channel = TypedScriptedChannel(exchanges: [
        (.selectFile(.mainFile, selectionP1: Iso7816Values.selectByFileIdP1), .selectedFile),
        (.selectElementaryFile(.cardAccess), .selectedFile),
        (
          .readBinary(offset: start, expectedLength: chunk),
          .status(.wrongExpectedLength(availableLength: suggestion))
        ),
        (
          .readBinary(offset: start, expectedLength: corrected),
          ResponseApdu(payload: Fixture.citizenCard, statusWord: .success)
        ),
      ])
      let access = try CardOperations(channel: channel, numbering: .citizen).readCardAccess()
      #expect(access.genericMappingSuite?.domain == .brainpoolP384r1)
      #expect(channel.isExhausted)
    }
  }

  @Test("A length correction is bounded to one empty reply at offset zero")
  internal func refusedCorrection() throws {
    let length = try #require(UInt8(exactly: Fixture.citizenCard.count))
    let status = StatusWord.wrongExpectedLength(availableLength: length)
    let refused = BinaryReadStep.failed(.unexpectedStatus(status))
    var repeated = BinaryReadAssembler(mode: .singleDerObject)
    repeated.accept(.status(status))
    repeated.accept(.status(status))
    #expect(repeated.nextStep == refused)
    var oversized = BinaryReadAssembler(mode: .singleDerObject)
    oversized.accept(.status(status))
    oversized.accept(
      ResponseApdu(payload: Fixture.citizenCard + Data([.zero]), statusWord: .success))
    #expect(oversized.nextStep == .failed(.oversizedChunk))
    var partial = BinaryReadAssembler(mode: .singleDerObject)
    partial.accept(ResponseApdu(payload: Fixture.citizenCard, statusWord: status))
    #expect(partial.nextStep == refused)
    var protected = BinaryReadAssembler(mode: .singleDerObject, chunkLength: .secureMessaged)
    protected.accept(.status(status))
    #expect(protected.nextStep == refused)
  }

  @Test("An unanswered command or unrecognized root refusal ends the read")
  internal func failedContext() throws {
    let channel = FailedSelection()
    #expect(throws: CardOperationError.exchangeUnanswered) {
      try CardOperations(channel: channel).readCardAccess()
    }
    #expect(channel.attempts == 1)
    let byIdentifier = CommandApdu.selectFile(
      .mainFile, selectionP1: Iso7816Values.selectByFileIdP1)
    let byName = CommandApdu.selectFile(.mainFile, selectionP1: Iso7816Values.selectByAidP1)
    let refused = TypedScriptedChannel(exchanges: [
      (byIdentifier, .status(.fileNotFound)), (byName, .status(.securityNotSatisfied)),
    ])
    #expect(throws: CardOperationError.selectRejected(.securityNotSatisfied)) {
      try CardOperations(channel: refused).readCardAccessFile()
    }
    #expect(refused.isExhausted)
  }
}

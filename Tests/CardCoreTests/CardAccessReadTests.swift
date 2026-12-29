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

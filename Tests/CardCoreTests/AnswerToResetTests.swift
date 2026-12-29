// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

/// ISO/IEC 7816-3 section 8 and PC/SC Part 3 section 3.1.3.2.3.
@Suite
internal struct AnswerToResetTests {
  /// Contactless Thales MultiApp v5, field observation in Documentation/card-types.md.
  private static let contactless = WireHex.data("3B8F80018031B865B08505102412246082900022")

  @Test
  internal func rejectsTruncationAndExtraBytesOnEitherInterface() throws {
    // DVV Technology note - ATR/ATS bytes v1.0, Thales MultiApp v5.0.
    let contact = WireHex.data("3B7F9600008031B865B085050011122460829000")
    let prefix = Data("reader".utf8)
    for frame in [contact, Self.contactless] {
      let whole = try #require(AnswerToReset(bytes: frame))
      let slice = (prefix + frame).dropFirst(prefix.count)
      #expect(AnswerToReset(bytes: slice) == whole)
      for count in frame.indices {
        #expect(AnswerToReset(bytes: frame.prefix(count)) == nil)
      }
      #expect(AnswerToReset(bytes: frame + prefix) == nil)
    }
  }

  @Test
  internal func checksConventionAndInterfaceBytePresence() {
    let inverse = WireHex.data("3F00")
    let invalidConvention = WireHex.data("0000")
    let missingDescriptor = WireHex.data("3B80")
    let tZeroDescriptor = WireHex.data("3B8000")
    #expect(AnswerToReset(bytes: inverse)?.historicalBytes.isEmpty == true)
    #expect(AnswerToReset(bytes: invalidConvention) == nil)
    #expect(AnswerToReset(bytes: missingDescriptor) == nil)
    #expect(AnswerToReset(bytes: tZeroDescriptor)?.historicalBytes.isEmpty == true)
  }

  @Test
  internal func enforcesTheFrameLimitAcrossProtocolGroups() {
    // ISO/IEC 7816-3 section 8, TS followed by at most 32 characters.
    let maximumLength = 33
    let convention = WireHex.data("3B")
    let nextGroup: UInt8 = 0x80
    let terminalGroup = WireHex.data("00")
    for length in (convention.count + terminalGroup.count)...(maximumLength + 1) {
      let repeatCount = length - convention.count - terminalGroup.count
      let chain = Data(repeating: nextGroup, count: repeatCount)
      let frame = convention + chain + terminalGroup
      #expect((AnswerToReset(bytes: frame) != nil) == (length <= maximumLength))
    }
    // TD1 offers T=1. TD2 returns to T=0, so TCK still covers both.
    let bothProtocols = WireHex.data("3B80810001")
    #expect(AnswerToReset(bytes: bothProtocols) != nil)
    #expect(AnswerToReset(bytes: bothProtocols.dropLast()) == nil)
  }

  @Test
  internal func readerTransportHintCannotAuthorizeCardRecognition() {
    let prefixOnly = WireHex.data("3B8F8001")
    let wrongDescriptor = WireHex.data("3B80810100")
    #expect(!AnswerToReset.indicatesContactlessInterface(bytes: prefixOnly))
    #expect(!AnswerToReset.indicatesContactlessInterface(bytes: wrongDescriptor))
    let body = Self.contactless.dropLast()
    for checkByte in UInt8.min...UInt8.max where checkByte != Self.contactless.last {
      let corrupt = body + Data([checkByte])
      #expect(AnswerToReset.indicatesContactlessInterface(bytes: corrupt))
      #expect(AnswerToReset(bytes: corrupt) == nil)
      #expect(FineidCardModel.refusesCanTravelDocument(answerToReset: corrupt))
    }
  }
}

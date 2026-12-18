// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
  import CardCore
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  @Suite
  internal struct LocalCardRecoveryTests {
    private struct Echo: CardChannel, Sendable {
      let readChunkLength = ReadChunkLength.plain

      func transmit(_ payload: Data) -> Data { payload }
    }

    private static let slot = "Contact Reader"

    // DVV Technology note - ATR/ATS bytes, MultiApp v5 contact example.
    private static let contact = Data([
      0x3B, 0x7F, 0x96, 0x00, 0x00, 0x80, 0x31, 0xB8, 0x65, 0xB0,
      0x85, 0x05, 0x00, 0x11, 0x12, 0x24, 0x60, 0x82, 0x90, 0x00,
    ])

    @Test
    internal func cancelledReadCannotSendFurtherCommands() throws {
      let recovery = RecoveryChannel(Echo())
      let session = recovery
      #expect(try session.transmit(Data()) == Data())
      recovery.cancel()
      #expect(throws: CancellationError.self) { try session.transmit(Data()) }
    }

    @Test
    internal func onlyOneUnclaimedContactSlot() {
      let reader = Self.slot
      let answer = Self.contact
      #expect(LocalCardRecovery.eligible(readerNames: [reader], claimed: [], answer: answer))
      #expect(!LocalCardRecovery.eligible(readerNames: [], claimed: [], answer: answer))
      #expect(!LocalCardRecovery.eligible(readerNames: [reader], claimed: [reader], answer: answer))
      #expect(
        !LocalCardRecovery.eligible(readerNames: [reader, "Other"], claimed: [], answer: answer))
    }

    @Test
    internal func excludesAntennaAndUnknownCards() {
      let antenna = Data([0x3B, 0x8F, 0x80, 0x01]) + Self.contact.suffix(15)
      for answer in [Data(), Data([0x3B, 0x00]), antenna] {
        #expect(
          !LocalCardRecovery.eligible(readerNames: [Self.slot], claimed: [], answer: answer))
      }
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A pure state machine that reads the currently selected EF in bounded
/// chunks, mirroring the reference implementation's loop.
///
/// `.toEndOfFile` reads until a short chunk, an empty chunk,
/// an end-of-file status, or the aggregate cap. Reading a short chunk as
/// the end of the file is only honest while the transport can carry a
/// full chunk home, so the chunk length is not a constant here but a
/// `ReadChunkLength` the transport chooses; the default is the plain
/// chunk every contact read has always used. `.singleDerObject` reads
/// exactly the one DER object at the file's start: once the object's
/// header is in hand its declared length becomes the cap, so the final
/// chunk asks for exactly the remaining bytes. That matters because the
/// card refuses a READ BINARY whose length overruns the file - it
/// returns end-of-file with zero bytes rather than a partial - so a
/// certificate (whose DER is shorter than the padded EF) must be read to
/// its exact size or it comes back truncated.
///
/// A protected FINEID certificate can fill the first reply. Its first
/// chunk already contains the header that determines the last read.
/// The assembler performs no I/O. `nextStep` says what to do; every
/// `transmit` response is fed back through `accept(_:)`. This keeps the
/// continuation logic fully testable without a card and lets the
/// transport stay a thin, dumb layer.
public struct BinaryReadAssembler: Equatable, Sendable {
  /// How the read decides it is complete.
  public enum Mode: Equatable, Sendable {
    /// Read to a short/empty chunk, end-of-file, or the aggregate cap.
    case toEndOfFile

    /// Read exactly the single DER object at offset zero.
    case singleDerObject

    /// Registration needs only the complete serial of a known citizen
    /// layout. Continue at the next offset if it does not fit.
    case registrationSerial

    /// A FINEID certificate file can start with one full protected chunk.
    case certificate
  }

  /// A size refusal limits the remainder of this file to standard reads.
  private enum Continuation: Equatable, Sendable {
    case unframed
    case standard
    case larger
  }

  /// The largest complete file direct READ BINARY can address.
  public static let maximumTotalLength = ReadOffset.maximumAddressableLength

  private let mode: Mode
  private let chunkLength: ReadChunkLength
  private var collected: Data
  private var offset: Int
  private var cap: Int
  private var knownDerLength = false
  private var continuation = Continuation.unframed
  private var firstReadCorrection: ExpectedResponseLength?
  private var terminal: BinaryReadStep?

  /// The exact field that ended a first-window registration read.
  internal private(set) var registrationSerial: TokenInfoFile.SerialField?

  /// A corrected length, failed read or unframed file contributes no bytes.
  internal var certificateProgress: CardOperationProgress? {
    guard mode == .certificate, knownDerLength, offset > 0 else { return nil }
    if case .failed = terminal { return nil }
    return .certificate(accepted: min(offset, cap), total: cap)
  }

  private var requestedCount: Int {
    if let firstReadCorrection { return firstReadCorrection.count }
    if mode == .registrationSerial, offset == 0 { return TokenInfoFile.serialWindow }
    let limit = continuation == .larger ? ReadChunkLength.secureMessagingCeiling : chunkLength.count
    return min(cap - offset, limit)
  }

  /// The next thing to do: transmit, or a terminal completion/failure.
  public var nextStep: BinaryReadStep {
    if let terminal {
      return terminal
    }
    let want = requestedCount
    guard
      let offsetUInt16 = UInt16(exactly: offset),
      let readOffset = ReadOffset(value: offsetUInt16),
      let expected = ExpectedResponseLength(count: want)
    else {
      return .failed(.objectTooLarge)
    }
    return .transmit(
      .readBinary(offset: readOffset, expectedLength: expected)
    )
  }

  /// Starts a read.
  ///
  /// `.toEndOfFile` with an expected length tightens the cap to it (pass
  /// nil to read up to the aggregate cap). `.singleDerObject` derives
  /// the cap from the object header as it arrives.
  ///
  /// `chunkLength` belongs to the transport the responses will come back
  /// over; its default is the plain chunk, so a caller that does not
  /// pass one gets exactly the command sequence contact reads have
  /// always sent.
  public init(
    mode: Mode = .toEndOfFile,
    expectedLength: Int? = nil,
    chunkLength: ReadChunkLength = .plain
  ) {
    if mode == .toEndOfFile, let expectedLength, expectedLength >= 1 {
      self.cap = min(expectedLength, Self.maximumTotalLength)
    } else {
      self.cap = Self.maximumTotalLength
    }
    self.mode = mode
    self.chunkLength = chunkLength
    if mode == .certificate, chunkLength == .secureMessaged {
      continuation = .larger
    }
    self.collected = Data()
    self.offset = 0
  }

  /// A larger protected read can fall back to the standard chunk size.
  private static func refusedLength(_ status: StatusWord) -> Bool {
    switch status {
    case .wrongLength, .wrongExpectedLength, .endOfFile, .success:
      true

    default:
      false
    }
  }

  /// Correct only the first empty READ BINARY at the original offset, once.
  ///
  /// A contact card can return 6Cxx for EF.CardAccess after an eID read.
  /// Its short Le uses 00 for 256. Never feed refused bytes to the DER parser.
  private func correction(for response: ResponseApdu, requested: Int) -> ExpectedResponseLength? {
    guard firstReadCorrection == nil, collected.isEmpty, response.payload.isEmpty else {
      return nil
    }
    switch response.statusWord {
    case .wrongExpectedLength(let suggested)
    where mode == .singleDerObject && chunkLength == .plain:
      let count = suggested == 0 ? ExpectedResponseLength.maximum : Int(suggested)
      return count == requested ? nil : ExpectedResponseLength(count: count)
    case .endOfFile
    where mode != .registrationSerial && !(mode == .certificate && chunkLength == .secureMessaged)
      && requested < ExpectedResponseLength.maximum:
      return ExpectedResponseLength(count: ExpectedResponseLength.maximum)
    default:
      return nil
    }
  }

  /// Feeds the response to the outstanding `transmit` step.
  ///
  /// Responses arriving after a terminal step are ignored.
  public mutating func accept(_ response: ResponseApdu) {
    guard terminal == nil else { return }
    let want = requestedCount
    let larger = continuation == .larger && want > chunkLength.count
    if larger, response.payload.isEmpty, Self.refusedLength(response.statusWord) {
      // Retry the same offset once at the original size, and stay there.
      continuation = .standard
      return
    }
    if let corrected = correction(for: response, requested: want) {
      firstReadCorrection = corrected
      return
    }
    guard response.statusWord == .success || response.statusWord == .endOfFile else {
      terminal = .failed(.unexpectedStatus(response.statusWord))
      return
    }
    let maximumAccepted = firstReadCorrection == nil ? want : min(want, cap - offset)
    firstReadCorrection = nil
    guard response.payload.count <= maximumAccepted else {
      terminal = .failed(.oversizedChunk)
      return
    }
    collected.append(response.payload)
    if offset == 0 { tightenCapForDerObject() }
    offset += response.payload.count
    guard terminal == nil else { return }

    finishChunk(response, requested: want, larger: larger)
  }

  private mutating func finishChunk(_ response: ResponseApdu, requested want: Int, larger: Bool) {
    let endOfFile = response.statusWord == .endOfFile
    if mode == .registrationSerial, offset == response.payload.count,
      let field = TokenInfoFile.SerialField(reply: response)
    {
      registrationSerial = field
      terminal = .complete(collected)
      return
    }
    if mode != .toEndOfFile, offset >= cap {
      terminal = .complete(collected.prefix(cap))
      return
    }
    let shortChunk = response.payload.count < want
    if larger, shortChunk, !endOfFile {
      // Keep returned bytes and continue from their actual end.
      continuation = .standard
      return
    }
    if mode != .toEndOfFile, shortChunk || endOfFile {
      // Only a validated header and the full declared content can complete
      // an object. A short contact reply alone cannot establish its size.
      // Registration requires a serial even if the very first read hit EOF.
      let emptyFile = collected.isEmpty && mode != .registrationSerial
      terminal = .failed(emptyFile ? .emptyFile : .truncatedObject)
      return
    }
    if response.payload.isEmpty || shortChunk || endOfFile || offset >= cap {
      terminal = collected.isEmpty ? .failed(.emptyFile) : .complete(collected)
    }
  }

  /// In DER mode, once the object header has arrived, sets the cap to
  /// the object's declared total so the final chunk is sized exactly.
  private mutating func tightenCapForDerObject() {
    guard mode != .toEndOfFile, cap == Self.maximumTotalLength else {
      return
    }
    if let total = DerObjectLength.total(of: collected), total >= 1 {
      guard total <= Self.maximumTotalLength else {
        terminal = .failed(.objectTooLarge)
        return
      }
      cap = total
      knownDerLength = true
      if chunkLength == .secureMessaged, continuation == .unframed { continuation = .larger }
    } else if !collected.isEmpty {
      terminal = .failed(.truncatedObject)
    }
  }
}

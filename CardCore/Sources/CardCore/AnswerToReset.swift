// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Historical bytes from an ISO/IEC 7816-3 answer to reset.
///
/// Contact and PC/SC contactless framing can differ for the same card model.
/// Only the historical bytes participate in model comparisons.
public struct AnswerToReset: Equatable, Sendable {
  /// Hex of the historical bytes: the card model's name in every
  /// framing.
  ///
  /// The same card answers differently on each interface and through
  /// each reader, and the historical bytes are the part that identifies
  /// it in all of them (`Documentation/card-types.md`). One card MODEL,
  /// not one card: a production batch shares the answer, so this keys
  /// which stored numbers are worth trying, never which card is present.
  public var modelKey: String {
    historicalBytes.map { String(format: "%02x", $0) }.joined()
  }

  /// The historical bytes, in order.
  public let historicalBytes: [UInt8]

  /// This organization profile is distinct from Cosmo X and has no travel application.
  public var indicatesIdMeOrganization: Bool {
    FineidCardTypeValues.idMeHistories.contains(historicalBytes)
  }

  /// Checks the convention, interface groups, historical count and TCK
  /// before any historical bytes can be used to select a card model.
  public init?(bytes: Data) {
    typealias Format = AnswerToResetValues
    guard bytes.count <= Format.maximumLength,
      bytes.first == Format.directConvention || bytes.first == Format.inverseConvention
    else { return nil }

    var remaining = bytes.dropFirst()
    guard let format = remaining.popFirst() else { return nil }
    let historicalCount = Int(format & Format.historicalCountMask)
    var presence = format & Format.interfacePresenceMask
    var needsCheckByte = false

    // Each Y bit accounts for one interface byte. When TD is present
    // it is the last in the group and announces the next group.
    while presence != 0 {
      let size = presence.nonzeroBitCount
      guard remaining.count >= size else { return nil }
      let group = remaining.prefix(size)
      remaining = remaining.dropFirst(size)
      guard presence & Format.announcesProtocol != 0, let descriptor = group.last else { break }
      if descriptor & Format.protocolMask != 0 { needsCheckByte = true }
      presence = descriptor & Format.interfacePresenceMask
    }

    // ISO/IEC 7816-3 section 8.2.5. TCK is required if a protocol
    // other than T=0 was offered. The XOR excludes only TS.
    if needsCheckByte {
      guard remaining.popLast() != nil, bytes.dropFirst().reduce(0, ^) == 0 else { return nil }
    }
    guard remaining.count == historicalCount else { return nil }
    self.historicalBytes = Array(remaining)
  }

  /// Reference histories are shared between the documented reader interfaces.
  internal init(reference: FineidCardTypeValues.Reference) {
    historicalBytes = reference.historicalBytes
    precondition(historicalBytes.count <= Int(AnswerToResetValues.historicalCountMask))
  }

  /// Whether `bytes` is the answer a PC/SC reader synthesizes for a
  /// card on its contactless interface.
  ///
  /// A contactless card has no answer to reset of its own; the reader
  /// constructs one with a fixed prefix (PC/SC part 3), and that
  /// prefix says which interface the card is on without opening a
  /// session or sending the card anything. A reader's slot answer is
  /// enough to ask this of.
  public static func indicatesContactlessInterface(bytes: Data) -> Bool {
    // This is a transport hint even if a reader returns a damaged TCK.
    // Only the validating initializer can authorize model recognition.
    typealias Format = AnswerToResetValues
    var reader = bytes.makeIterator()
    guard reader.next() == Format.directConvention, let format = reader.next(),
      format & Format.interfacePresenceMask == Format.announcesProtocol,
      reader.next() == Format.contactlessFirstProtocol,
      reader.next() == Format.contactlessLastProtocol
    else { return false }
    return reader.next() != nil
  }

  /// Whether `bytes` carries an EstEID 2018 (Cosmo v8 or Cosmo X)
  /// historical-bytes marker (ID1 Developer Guide 2025 sections 5.2-5.3).
  ///
  /// Routing hint only for selecting the IAS-ECC root AID before PACE on
  /// NFC; never a trust or identity assertion.
  public static func indicatesEstonian2018(bytes: Data) -> Bool {
    let searchSpace = Self(bytes: bytes).map { Data($0.historicalBytes) } ?? bytes
    return searchSpace.contains(EstonianEidValues.legacyCosmoV8Marker)
      || searchSpace.contains(EstonianEidValues.legacyCosmoXMarker)
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The custodian's word on the card it holds and on its card reader (RAPP
/// v26.12.29 §7.1, §8.4): the body of `card.status`.
public struct RappCardStatus: Equatable, Sendable {
  /// Evidence for qualified signing on this card, independent of PIN 1.
  public enum Signing: String, Sendable {
    /// The phone can offer qualified signing.
    case available = "available"
    /// A chosen document can trigger a PIN-free qualified certificate read.
    case onDemand = "on_demand"
    /// The card requires its initial PIN 2 to be changed.
    case pin2ChangeRequired = "pin2_change_required"
    /// No usable signing credential has been established.
    case unavailable = "unavailable"

    /// Only a document flow can request a deferred leaf.
    public var acceptsDocument: Bool { self == .available || self == .onDemand }
  }

  /// An absent card carries this many zero bytes (§8.4 item 2).
  private static var absentFingerprint: Data { Data(count: RappCertificateFingerprint.byteCount) }

  /// The card the custodian holds.
  public let card: RappCardPresence
  /// Whether a contact card reader is connected to the custodian.
  public let reader: RappCardReader
  /// The phone's current assessment, never authorization to spend a PIN attempt.
  public let signing: Signing
  /// A standalone scanner can read a document independently of the reported identity.
  public let travel: Bool
  /// A read bound to the reported card is currently available.
  public let cardTravel: Bool

  internal var wireBody: [String: WireValue] {
    let (present, fingerprint): (Bool, Data) =
      switch card {
      case .present(let named):
        (true, named.digest)

      case .absent:
        (false, Self.absentFingerprint)
      }
    return [
      "travel": .boolean(travel),
      "card_travel": .boolean(cardTravel),
      "card_present": .boolean(present),
      "signing": .text(signing.rawValue),
      "reader_attached": .boolean(reader == .attached),
      "certificate_fingerprint": .bytes(fingerprint),
    ]
  }

  /// The custodian holds `card`, and `reader` says whether a contact card
  /// reader is connected to it.
  public init(
    card: RappCardPresence,
    reader: RappCardReader,
    signing: Signing,
    travel: Bool = false,
    cardTravel: Bool = false
  ) {
    self.travel = travel
    self.cardTravel = card != .absent && cardTravel
    self.signing = card == .absent ? .unavailable : signing
    self.card = card
    self.reader = reader
  }

  /// A received `card.status` body: every field present and no other, a
  /// present card naming a nonzero fingerprint and an absent one the zero
  /// fingerprint.
  internal static func from(wireBody: [String: WireValue]) throws -> Self {
    var body = wireBody
    let hasScanner = try takeBoolean(&body, "travel")
    let bound = try takeBoolean(&body, "card_travel")
    let present = try takeBoolean(&body, "card_present")
    guard present || !bound else { throw MessageFieldError.invalidField("card_travel") }
    guard let reportedSigning = Signing(rawValue: try takeMessageText(&body, "signing")),
      present || reportedSigning == .unavailable
    else { throw MessageFieldError.invalidField("signing") }
    let readerAttached = try takeBoolean(&body, "reader_attached")
    let fingerprint = try takeBytes(&body, "certificate_fingerprint")
    guard body.isEmpty else { throw WireError.unknownField }
    let attachment: RappCardReader = readerAttached ? .attached : .absent
    if present, let named = RappCertificateFingerprint(received: fingerprint) {
      return Self(
        card: .present(named), reader: attachment, signing: reportedSigning,
        travel: hasScanner, cardTravel: bound)
    }
    guard !present, fingerprint == absentFingerprint else {
      throw MessageFieldError.invalidField("certificate_fingerprint")
    }
    return Self(card: .absent, reader: attachment, signing: reportedSigning, travel: hasScanner)
  }

  /// Only the selected capability and, for a bound read, the exact leaf count.
  public func offersTravel(matching certificate: RappCertificateFingerprint?) -> Bool {
    guard let certificate else { return travel }
    return cardTravel && card == .present(certificate)
  }
}

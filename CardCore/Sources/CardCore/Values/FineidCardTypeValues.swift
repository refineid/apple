// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Reference histories from DVV Technology note - ATR/ATS bytes v1.0,
/// FINEID S4-1 v4.2 sections 3.3.1-2, and the Finnish passport observation.
internal enum FineidCardTypeValues {
  private typealias Field = CompactHistory.Field

  fileprivate enum Application {
    case citizen(country: UInt16)
    case passport
  }

  /// OS versions in the DVV note's MultiApp pre-issuing objects.
  internal enum Generation: UInt8 {
    case gemaltoV3 = 0x03
    case gemaltoV4 = 0x04
    case thalesV5 = 0x05

    internal var name: String {
      switch self {
      case .gemaltoV3:
        "Gemalto MultiApp v3"
      case .gemaltoV4:
        "Gemalto MultiApp v4"
      case .thalesV5:
        "Thales MultiApp v5"
      }
    }
  }

  fileprivate enum Source {
    case issuer(String)
    case legacy(UInt16)
    case multiApp(FineidPreIssuingData, Application)
    case organization(lifeCycle: UInt8, status: UInt16?)
  }

  /// An exact historical match used for display and legacy-card refusal.
  internal struct Reference {
    internal let name: String
    fileprivate let source: Source

    internal var historicalBytes: [UInt8] {
      switch source {
      case .issuer(let marker):
        return [CompactHistory.statusInField] + Field.issuerData(marker).encoded
      case .legacy(let identifier):
        let preIssuing = Field.legacyPreIssuing(identifier).encoded
        return [CompactHistory.statusInField] + preIssuing + legacyMarker
      case .multiApp(let identity, let application):
        var fields: [Field]
        switch application {
        case .citizen(let country):
          fields = [.service(eidServices), .multiApp(identity), .country(country)]
        case .passport:
          fields = [.service(passportServices), .multiApp(identity)]
        }
        fields.append(.status(Iso7816Values.swSuccess))
        return [CompactHistory.statusInField] + fields.flatMap(\.encoded)
      case .organization(let lifeCycle, let status):
        return organizationHistory + [lifeCycle] + (status?.transmittedOctets ?? [])
      }
    }
  }

  /// ISO/IEC 14443-4 maximum ATS length including TL.
  internal static let atsMaximumLength = 254

  /// Family and product names from FINEID S4-1 v4.2 section 3.3.1.
  internal static let preIssuingFamilyMarker: UInt8 = 0xB0
  internal static let preIssuingProductMarker: UInt8 = 0x85

  /// FINEID S4-1 v4.2 section 3.3.1, MAV5.0 and MAV5.1 respectively.
  private static let initialProgram: UInt8 = 0x00
  private static let thalesV50Chip: UInt8 = 0x11
  private static let thalesV51Program: UInt8 = 0x10
  private static let thalesV51Chip: UInt8 = 0x24
  internal static let eidServices: UInt8 = 0xB8
  private static let finlandCountryIndicator: UInt16 = 0x2460

  /// Finnish passport PC/SC observation on 2026-12-19, without EF.DIR.
  internal static let passportServices: UInt8 = 0xD8

  /// DVV Technology note v1.0, Gemalto MultiApp v4.2 and v3.0.
  private static let gemaltoV42Program: UInt8 = 0x02
  private static let gemaltoV42Chip: UInt8 = 0x1B
  private static let gemaltoV30Chip: UInt8 = 0xEF
  private static let gemaltoCountryIndicator: UInt16 = 0x00F6

  internal static let thalesV50 = multiApp(
    name: "Thales MultiApp v5.0 (FINEID S4-1 v4.0)", generation: .thalesV5,
    program: initialProgram, chip: thalesV50Chip,
    application: .citizen(country: finlandCountryIndicator))
  internal static let thalesV51 = multiApp(
    name: "Thales MultiApp v5.1 (FINEID S4-1 v4.2)", generation: .thalesV5,
    program: thalesV51Program, chip: thalesV51Chip,
    application: .citizen(country: finlandCountryIndicator))
  internal static let gemaltoV42 = multiApp(
    name: "Gemalto MultiApp v4.2 (FINEID S4-1 v3.1)", generation: .gemaltoV4,
    program: gemaltoV42Program, chip: gemaltoV42Chip,
    application: .citizen(country: gemaltoCountryIndicator))
  private static let gemaltoV30 = multiApp(
    name: "Gemalto MultiApp v3.0 (FINEID S4-1 v3.0)", generation: .gemaltoV3,
    program: initialProgram, chip: gemaltoV30Chip,
    application: .citizen(country: gemaltoCountryIndicator))
  internal static let passport = multiApp(
    name: "Finnish Passport (ICAO 9303)", generation: .thalesV5,
    program: initialProgram, chip: thalesV50Chip, application: .passport)

  /// DVV Technology note v1.0, Idemia and Oberthur organizational cards.
  private static let organizationPreIssuing: UInt32 = 0x0429_ECC1
  private static let organizationCapabilitiesObject: UInt32 = 0x7394_0180
  private static let cosmoXIndicator: UInt8 = 0x83
  private static let idMeIndicator: UInt8 = 0x82
  private static let organizationHistory =
    [CompactHistory.statusAtEnd] + Field.service(eidServices).encoded
    + Field.organizationPreIssuing(organizationPreIssuing).encoded
    + organizationCapabilitiesObject.transmittedOctets

  internal static let cosmoX = Reference(
    name: "Idemia Cosmo X (FINEID S1 v5.0)",
    source: .organization(lifeCycle: cosmoXIndicator, status: nil))
  private static let idMe = Reference(
    name: "Idemia ID.me IDeal Citiz 2.17-i (FINEID S1 v4.0)",
    source: .organization(lifeCycle: idMeIndicator, status: nil))
  /// FINEID S1 v4.0 organizational section 1, ID.me contactless ATR, issuer data tag 5.
  private static let idMeContactless = Reference(name: idMe.name, source: .issuer("CITIZ21"))
  private static let oberthur = Reference(
    name: "Oberthur Cosmo v7 IAS-ECC",
    source: .organization(lifeCycle: idMeIndicator, status: Iso7816Values.swSuccess))

  /// DVV Technology note v1.0, Setec and Segenmark legacy platforms.
  private static let setecPreIssuing: UInt16 = 0x0051
  private static let segenmarkPreIssuing: UInt16 = 0x0154
  private static let legacyMarker = Array("VFinEID".utf8)

  /// ID.me has distinct contact and NFC histories, both for the S1 v4.0 profile.
  internal static let idMeHistories = [idMe, idMeContactless].map(\.historicalBytes)

  /// Exact legacy identifications for which even a manual travel read is refused.
  internal static let withoutTravelDocument = [
    cosmoX, idMe, idMeContactless, oberthur,
    Reference(name: "Setec SetCOS 5.1.X", source: .legacy(setecPreIssuing)),
    Reference(name: "Segenmark FINEID", source: .legacy(segenmarkPreIssuing)),
  ]

  internal static let exact =
    [passport, thalesV50, thalesV51, gemaltoV42, gemaltoV30]
    + withoutTravelDocument

  /// FINEID S4-1 v4.2 section 3.3.2 and DVV Technology note v1.0.
  private static let multiAppFrameFormat: UInt8 = 0x78
  private static let multiAppBitRates: UInt8 = 0x77
  private static let multiAppWaitingTimes: UInt8 = 0x95
  private static let multiAppCidSupport: UInt8 = 0x02

  /// MultiApp historical characters from FINEID S4-1 section 3.3.1.
  private static func multiApp(
    name: String,
    generation: Generation,
    program: UInt8,
    chip: UInt8,
    application: Application
  ) -> Reference {
    let identity = FineidPreIssuingData(
      familyName: preIssuingFamilyMarker, productName: preIssuingProductMarker,
      osVersion: generation.rawValue, programVersion: program, chipIdentifier: chip)
    return Reference(name: name, source: .multiApp(identity, application))
  }

  /// The ATS carries the same history after TL and the interface bytes.
  internal static func multiAppAts(_ card: Reference) -> AnswerToSelect {
    let body =
      [multiAppFrameFormat, multiAppBitRates, multiAppWaitingTimes, multiAppCidSupport]
      + card.historicalBytes
    let frame = Data([UInt8(body.count + 1)] + body)
    guard let answer = AnswerToSelect(bytes: frame) else {
      preconditionFailure("Invalid MultiApp ATS reference")
    }
    return answer
  }

}

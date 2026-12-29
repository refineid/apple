// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Independent reference vectors from DVV Technology note - ATR/ATS bytes
/// v1.0 (2024-08-12) unless another source is given.
internal enum CardAnswers {
  internal static let thalesV50 = WireHex.data("3B7F9600008031B865B085050011122460829000")
  internal static let gemaltoV42 = WireHex.data("3B7F9600008031B865B08504021B1200F6829000")
  internal static let gemaltoV30 = WireHex.data("3B7F9600008031B865B0850300EF1200F6829000")
  internal static let cosmoX = WireHex.data("3BDD96008031FE450031B8640429ECC1739401808349")
  internal static let idMe = WireHex.data("3BDD96008031FE450031B8640429ECC1739401808248")
  internal static let idMeContactless = WireHex.data("3B8980018057434954495A323191")
  internal static let oberthurAsPrinted = WireHex.data(
    "3BDF96008031FE450031B8640429ECC17394018082900000")

  /// Synthetic repair of the DVV Oberthur example, replacing only the TCK
  /// with the XOR of T0 through the final historical byte (ISO 7816-3).
  internal static let oberthur = WireHex.data("3BDF96008031FE450031B8640429ECC173940180829000DA")
  internal static let setec = WireHex.data("3B7B000000806200515646696E454944")
  internal static let segenmark = WireHex.data("3B7B180000806201545646696E454944")
  internal static let thalesV50Ats = WireHex.data("14787795028031B865B085050011122460829000")
  internal static let gemaltoV42Ats = WireHex.data("14787795028031B865B08504021B1200F6829000")
  internal static let malformedCosmoX = WireHex.data("3B8980010031B8640429ECC17394018083")

  /// FINEID S4-1 v4.2 sections 3.3.1-2, MAV5.1.
  internal static let thalesV51 = WireHex.data("3B7F9600008031B865B085051024122460829000")
  internal static let thalesV51Ats = WireHex.data("14787795028031B865B085051024122460829000")

  /// PC/SC field observations in Documentation/card-types.md.
  internal static let thalesV51Contactless = WireHex.data(
    "3B8F80018031B865B08505102412246082900022")
  internal static let cosmoXContactless = WireHex.data("3B8D80010031B8640429ECC1739401808304")
  internal static let passport = WireHex.data("3B8C80018031D865B08505001182900032")

  /// RIA ID1 Developer Guide 2025 sections 5.2 and 5.3.
  internal static let estonianV8 = WireHex.data("3BDB960080B1FE451F830012233F536549440F9000F1")
  internal static let estonianX = WireHex.data("3BDC960080B1FE451F830012233F54654944320F9000C3")
  internal static let estonianV8Contactless = WireHex.data("3B8B80010012233F536549440F9000A0")
  internal static let estonianXAsPrinted = WireHex.data("3B8B80010012233F54654944320F9000A0")

  /// Synthetic PC/SC framing of the Cosmo X contact history, with its own
  /// historical count and TCK.
  ///
  /// The printed frame repeats both from Cosmo v8.
  internal static let estonianXContactless = WireHex.data("3B8C80010012233F54654944320F900092")
}

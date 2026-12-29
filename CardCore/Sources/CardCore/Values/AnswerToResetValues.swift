// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// ISO/IEC 7816-3 section 8 and PC/SC Part 3 section 3.1.3.2.3.
internal enum AnswerToResetValues {
  /// ISO/IEC 7816-3 section 8, TS and at most 32 following characters.
  internal static let maximumLength = 33

  /// ISO/IEC 7816-3 section 8.1, the two transmission conventions (TS).
  internal static let directConvention: UInt8 = 0x3B
  internal static let inverseConvention: UInt8 = 0x3F

  /// ISO/IEC 7816-3 section 8.2, K in T0 and T in each TD.
  internal static let historicalCountMask: UInt8 = 0x0F
  internal static let interfacePresenceMask = ~historicalCountMask
  internal static let protocolMask = ~interfacePresenceMask

  /// ISO/IEC 7816-3 section 8.2, the Y bit announcing TD.
  internal static let announcesProtocol: UInt8 = 0x80

  /// PC/SC Part 3 section 3.1.3.2.3, the synthesized TD1 announces
  /// only TD2, which selects T=1 with no further interface bytes.
  internal static let contactlessFirstProtocol = announcesProtocol
  internal static let contactlessLastProtocol: UInt8 = 0x01
}

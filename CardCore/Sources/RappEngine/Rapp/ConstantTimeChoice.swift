// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A branchless boolean represented as an all-zero or all-one 64-bit mask.
internal struct ConstantTimeChoice: Equatable, Sendable {
  /// Mask with every bit set, representing true.
  private static let allOnes: UInt64 = ~0

  /// Shift moving the sign bit of a 64-bit word to bit 0.
  private static let topBitShift = UInt64.bitWidth - 1

  /// Mask isolating bit 0 of a byte.
  private static let lowByteBitMask: UInt8 = 1

  /// Mask isolating bit 0 of a 64-bit word.
  private static let lowWordBitMask: UInt64 = 1

  /// Either `0` (false) or `~0` (true).
  internal let mask: UInt64

  /// Whether this choice is true; inspect only at public validation boundaries.
  internal var isTrue: Bool { mask != 0 }

  /// Low-byte mask (`0` or `UInt8.max`) for byte-wise selection.
  internal var byteMask: UInt8 { UInt8(truncatingIfNeeded: mask) }

  /// Builds a choice from a single bit (`0` or `1`) without branching.
  internal init(bit: UInt8) {
    let isolated = UInt64(bit & Self.lowByteBitMask)
    mask = Self.opaque(0 &- isolated)
  }

  /// Builds a choice from a single 64-bit bit (`0` or `1`) without branching.
  internal init(bit: UInt64) {
    let isolated = bit & Self.lowWordBitMask
    mask = Self.opaque(0 &- isolated)
  }

  private init(mask: UInt64) {
    self.mask = mask
  }

  /// Compiler optimization barrier preventing LLVM from collapsing masks into
  /// conditional branches or secret-dependent address selection (`csel`/`cmov`
  /// followed by memory loads).
  @_optimize(none)
  private static func opaque(_ value: UInt64) -> UInt64 {
    value
  }

  /// Constant-time predicate for `value == 0`.
  internal static func isZero(_ value: UInt64) -> Self {
    let hidden = opaque(value)
    let nonZero = (hidden | (0 &- hidden)) >> Self.topBitShift
    return Self(bit: nonZero ^ Self.lowWordBitMask)
  }

  /// Constant-time predicate for `value != 0`.
  internal static func isNonZero(_ value: UInt64) -> Self {
    let hidden = opaque(value)
    let nonZero = (hidden | (0 &- hidden)) >> Self.topBitShift
    return Self(bit: nonZero)
  }

  /// Constant-time byte equality for fixed-length encodings and tags.
  ///
  /// The length check itself is public; bytes are compared without early exit.
  internal static func bytesEqual(_ lhs: Data, _ rhs: Data) -> Self {
    guard lhs.count == rhs.count else { return Self(bit: UInt64.zero) }
    var difference: UInt8 = 0
    for (left, right) in zip(lhs, rhs) {
      difference |= left ^ right
    }
    return isZero(UInt64(difference))
  }

  internal static prefix func ! (operand: Self) -> Self {
    Self(mask: operand.mask ^ Self.allOnes)
  }

  internal static func | (lhs: Self, rhs: Self) -> Self {
    Self(mask: lhs.mask | rhs.mask)
  }

  internal static func & (lhs: Self, rhs: Self) -> Self {
    Self(mask: lhs.mask & rhs.mask)
  }

  /// Selects `ifTrue` when `self` is true and `ifFalse` otherwise, without branching.
  internal func select(_ ifTrue: UInt64, _ ifFalse: UInt64) -> UInt64 {
    ifFalse ^ (mask & (ifTrue ^ ifFalse))
  }

  /// Selects `ifTrue` when `self` is true and `ifFalse` otherwise, without branching.
  internal func select(_ ifTrue: UInt8, _ ifFalse: UInt8) -> UInt8 {
    ifFalse ^ (byteMask & (ifTrue ^ ifFalse))
  }
}

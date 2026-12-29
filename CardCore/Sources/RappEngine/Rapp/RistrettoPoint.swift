// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Point in Ristretto255 / Curve25519 in extended Edwards coordinates: (coordX:coordY:coordZ:coordT).
internal struct RistrettoPoint: Equatable, Sendable {
  /// RFC 9496 section 4.3.4 maps two field encodings independently.
  private static let uniformByteCount =
    FieldElement51.encodedByteCount + FieldElement51.encodedByteCount

  internal static let identity = Self(
    coordX: .zero,
    coordY: .one,
    coordZ: .one,
    coordT: .zero
  )

  private let coordX: FieldElement51
  private let coordY: FieldElement51
  private let coordZ: FieldElement51
  private let coordT: FieldElement51

  internal static func + (lhs: Self, rhs: Self) -> Self {
    let termX1 = lhs.coordX
    let termY1 = lhs.coordY
    let termZ1 = lhs.coordZ
    let termT1 = lhs.coordT

    let termX2 = rhs.coordX
    let termY2 = rhs.coordY
    let termZ2 = rhs.coordZ
    let termT2 = rhs.coordT

    let termA = (termY1 - termX1) * (termY2 - termX2)
    let termB = (termY1 + termX1) * (termY2 + termX2)
    let termC = termT1 * FieldElement51.edwardsD.doubled() * termT2
    let termD = termZ1.doubled() * termZ2
    let termE = termB - termA
    let termF = termD - termC
    let termG = termD + termC
    let termH = termB + termA

    return Self(
      coordX: termE * termF,
      coordY: termG * termH,
      coordZ: termF * termG,
      coordT: termE * termH
    )
  }

  internal static func += (lhs: inout Self, rhs: Self) {
    lhs = lhs + rhs
  }

  internal static func == (lhs: Self, rhs: Self) -> Bool {
    let x1y2 = lhs.coordX * rhs.coordY
    let y1x2 = lhs.coordY * rhs.coordX
    let x1x2 = lhs.coordX * rhs.coordX
    let y1y2 = lhs.coordY * rhs.coordY
    return (x1y2 == y1x2) || (y1y2 == x1x2)
  }

  /// Decode canonical 32-byte Ristretto encoding (RFC 9496 Section 4.3.1).
  internal static func decompress(_ bytes: Data) -> Self? {
    guard let varS = FieldElement51(maskingHighBitOf: bytes),
      varS.canonicalBytes() == bytes, !varS.isNegative
    else { return nil }

    let squareS = varS.square()
    let termU1 = FieldElement51.one - squareS
    let termU2 = FieldElement51.one + squareS
    let termU2Sq = termU2.square()
    let termV = -(FieldElement51.edwardsD * termU1.square()) - termU2Sq

    let (wasSquare, invsqrtVal) = FieldElement51.sqrtRatioI(elemU: .one, elemV: termV * termU2Sq)
    let denX = invsqrtVal * termU2
    let denY = invsqrtVal * denX * termV

    var pointX = varS.doubled() * denX
    if pointX.isNegative {
      pointX = -pointX
    }
    let pointY = termU1 * denY
    let pointT = pointX * pointY

    if !wasSquare || pointT.isNegative || pointY.isZero {
      return nil
    }

    return Self(coordX: pointX, coordY: pointY, coordZ: .one, coordT: pointT)
  }

  /// Ristretto-flavored Elligator map (RFC 9496 Section 4.3.4 MAP).
  private static func elligator(_ stepR0: FieldElement51) -> Self {
    let stepR = FieldElement51.sqrtM1 * stepR0.square()
    let stepNs = (stepR + .one) * FieldElement51.oneMinusDSq
    let stepD =
      (-FieldElement51.one - FieldElement51.edwardsD * stepR) * (stepR + FieldElement51.edwardsD)

    let (nsDIsSquare, candidateS) = FieldElement51.sqrtRatioI(elemU: stepNs, elemV: stepD)
    var stepS = candidateS
    var stepSPrime = stepS * stepR0
    if !stepSPrime.isNegative {
      stepSPrime = -stepSPrime
    }

    var stepC = FieldElement51.minusOne
    if !nsDIsSquare {
      stepS = stepSPrime
      stepC = stepR
    }

    let stepNt = stepC * (stepR - .one) * FieldElement51.dMinusOneSq - stepD
    let stepSSq = stepS.square()

    let pointX = stepS.doubled() * stepD
    let pointZ = stepNt * FieldElement51.sqrtAdMinusOne
    let pointY = FieldElement51.one - stepSSq
    let pointT = FieldElement51.one + stepSSq

    return Self(
      coordX: pointX * pointT,
      coordY: pointY * pointZ,
      coordZ: pointZ * pointT,
      coordT: pointX * pointY
    )
  }

  /// Derive uniform group element from 64 uniform bytes (RFC 9496 Section 4.3.4).
  internal static func fromUniformBytes(_ bytes: Data) -> Self? {
    guard bytes.count == uniformByteCount,
      let first = FieldElement51(maskingHighBitOf: bytes.prefix(FieldElement51.encodedByteCount)),
      let last = FieldElement51(maskingHighBitOf: bytes.suffix(FieldElement51.encodedByteCount))
    else { return nil }
    return elligator(first) + elligator(last)
  }

  private func double() -> Self {
    let termA = coordX.square()
    let termB = coordY.square()
    let termC = coordZ.square().doubled()
    let termD = -termA
    let termE = (coordX + coordY).square() - termA - termB
    let termG = termD + termB
    let termF = termG - termC
    let termH = termD - termB

    return Self(
      coordX: termE * termF,
      coordY: termG * termH,
      coordZ: termF * termG,
      coordT: termE * termH
    )
  }

  /// Scalar multiplication by a 32-byte little-endian scalar.
  internal func scalarMul(_ scalarBytes: Data) -> Self {
    var result = Self.identity
    for byteVal in scalarBytes.reversed() {
      for bitIndex in (0..<UInt8.bitWidth).reversed() {
        result = result.double()
        if ((byteVal >> bitIndex) & 1) == 1 {
          result += self
        }
      }
    }
    return result
  }

  /// Compress to canonical 32-byte Ristretto encoding (RFC 9496 Section 4.3.2).
  internal func compress() -> Data {
    var curX = coordX
    var curY = coordY
    let curZ = coordZ
    let curT = coordT

    let termU1 = (curZ + curY) * (curZ - curY)
    let termU2 = curX * curY
    let (_, invsqrtVal) = FieldElement51.sqrtRatioI(elemU: .one, elemV: termU1 * termU2.square())
    let den1 = invsqrtVal * termU1
    let den2 = invsqrtVal * termU2
    let zInv = den1 * den2 * curT
    var denInv = den2

    let pointIx = curX * FieldElement51.sqrtM1
    let pointIy = curY * FieldElement51.sqrtM1
    let enchantedDen = den1 * FieldElement51.invsqrtAMinusD

    let rotate = (curT * zInv).isNegative
    if rotate {
      curX = pointIy
      curY = pointIx
      denInv = enchantedDen
    }

    if (curX * zInv).isNegative {
      curY = -curY
    }

    var varS = denInv * (curZ - curY)
    if varS.isNegative {
      varS = -varS
    }

    return varS.canonicalBytes()
  }
}

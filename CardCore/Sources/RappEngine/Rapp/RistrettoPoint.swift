// Copyright Petri Koistinen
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

  internal static func select(
    _ ifTrue: Self,
    _ ifFalse: Self,
    when choice: ConstantTimeChoice
  ) -> Self {
    Self(
      coordX: FieldElement51.select(ifTrue.coordX, ifFalse.coordX, when: choice),
      coordY: FieldElement51.select(ifTrue.coordY, ifFalse.coordY, when: choice),
      coordZ: FieldElement51.select(ifTrue.coordZ, ifFalse.coordZ, when: choice),
      coordT: FieldElement51.select(ifTrue.coordT, ifFalse.coordT, when: choice)
    )
  }

  internal static func == (lhs: Self, rhs: Self) -> Bool {
    let x1y2 = lhs.coordX * rhs.coordY
    let y1x2 = lhs.coordY * rhs.coordX
    let x1x2 = lhs.coordX * rhs.coordX
    let y1y2 = lhs.coordY * rhs.coordY
    return (FieldElement51.ctEqual(x1y2, y1x2) | FieldElement51.ctEqual(y1y2, x1x2)).isTrue
  }

  /// Decode canonical 32-byte Ristretto encoding (RFC 9496 Section 4.3.1).
  internal static func decompress(_ bytes: Data) -> Self? {
    guard let varS = FieldElement51(maskingHighBitOf: bytes) else { return nil }
    let canonicalInput =
      ConstantTimeChoice.bytesEqual(varS.canonicalBytes(), bytes) & !varS.isNegativeChoice
    guard canonicalInput.isTrue else { return nil }

    let squareS = varS.square()
    let termU1 = FieldElement51.one - squareS
    let termU2 = FieldElement51.one + squareS
    let termU2Sq = termU2.square()
    let termV = -(FieldElement51.edwardsD * termU1.square()) - termU2Sq

    let (wasSquare, invsqrtVal) = FieldElement51.sqrtRatioI(elemU: .one, elemV: termV * termU2Sq)
    let denX = invsqrtVal * termU2
    let denY = invsqrtVal * denX * termV

    let rawX = varS.doubled() * denX
    let pointX = rawX.negated(if: rawX.isNegativeChoice)
    let pointY = termU1 * denY
    let pointT = pointX * pointY

    let valid = wasSquare & !pointT.isNegativeChoice & !pointY.isZeroChoice
    guard valid.isTrue else { return nil }

    return Self(coordX: pointX, coordY: pointY, coordZ: .one, coordT: pointT)
  }

  /// Ristretto-flavored Elligator map (RFC 9496 Section 4.3.4 MAP).
  private static func elligator(_ stepR0: FieldElement51) -> Self {
    let stepR = FieldElement51.sqrtM1 * stepR0.square()
    let stepNs = (stepR + .one) * FieldElement51.oneMinusDSq
    let stepD =
      (-FieldElement51.one - FieldElement51.edwardsD * stepR) * (stepR + FieldElement51.edwardsD)

    let (nsDIsSquare, candidateS) = FieldElement51.sqrtRatioI(elemU: stepNs, elemV: stepD)
    let rawSPrime = candidateS * stepR0
    let stepSPrime = rawSPrime.negated(if: !rawSPrime.isNegativeChoice)

    let usePrime = !nsDIsSquare
    let stepS = FieldElement51.select(stepSPrime, candidateS, when: usePrime)
    let stepC = FieldElement51.select(stepR, .minusOne, when: usePrime)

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

  internal func double() -> Self {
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

  /// Compress to canonical 32-byte Ristretto encoding (RFC 9496 Section 4.3.2).
  internal func compress() -> Data {
    let curX = coordX
    let curY = coordY
    let curZ = coordZ
    let curT = coordT

    let termU1 = (curZ + curY) * (curZ - curY)
    let termU2 = curX * curY
    let (_, invsqrtVal) = FieldElement51.sqrtRatioI(elemU: .one, elemV: termU1 * termU2.square())
    let den1 = invsqrtVal * termU1
    let den2 = invsqrtVal * termU2
    let zInv = den1 * den2 * curT

    let pointIx = curX * FieldElement51.sqrtM1
    let pointIy = curY * FieldElement51.sqrtM1
    let enchantedDen = den1 * FieldElement51.invsqrtAMinusD

    let rotate = (curT * zInv).isNegativeChoice
    let rotatedX = FieldElement51.select(pointIy, curX, when: rotate)
    let rotatedY = FieldElement51.select(pointIx, curY, when: rotate)
    let denInv = FieldElement51.select(enchantedDen, den2, when: rotate)

    let flippedY = rotatedY.negated(if: (rotatedX * zInv).isNegativeChoice)
    let rawS = denInv * (curZ - flippedY)
    let varS = rawS.negated(if: rawS.isNegativeChoice)

    return varS.canonicalBytes()
  }
}

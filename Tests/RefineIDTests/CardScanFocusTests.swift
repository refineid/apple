// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Testing

@testable import RefineIDTestHost

@Suite
internal struct CardScanFocusTests {
  private static let midpoint: CGFloat = 0.5
  private static let preferredSide: CGFloat = 0.6
  private static let wideMinimum: CGFloat = 0.875
  private static let smallMinimum: CGFloat = 0.25

  @Test
  internal func centersFocusAndExposureOnThePreferredRegion() throws {
    let focus = CardScanFocus(minimumSize: .zero)
    let rectangle = try #require(focus.rectangle)
    #expect(rectangle.width == Self.preferredSide)
    #expect(rectangle.height == Self.preferredSide)
    #expect(rectangle.midX == Self.midpoint)
    #expect(rectangle.midY == Self.midpoint)
    #expect(focus.point == CGPoint(x: rectangle.midX, y: rectangle.midY))
  }

  @Test
  internal func expandsOnlyTheAxisThatRequiresMoreRoom() throws {
    let minimum = CGSize(width: Self.wideMinimum, height: Self.smallMinimum)
    let focus = CardScanFocus(minimumSize: minimum)
    let rectangle = try #require(focus.rectangle)
    #expect(rectangle.width == minimum.width)
    #expect(rectangle.height == Self.preferredSide)
    #expect(rectangle.midX == Self.midpoint)
    #expect(rectangle.midY == Self.midpoint)
  }

  @Test
  internal func acceptsAFullFrameMinimumWithoutMovingOffCenter() {
    let frame = CGRect(x: 0, y: 0, width: 1, height: 1)
    let focus = CardScanFocus(minimumSize: frame.size)
    #expect(focus.rectangle == frame)
  }

  @Test
  internal func fallsBackToCenterForMissingOrUnusableRectangles() {
    let center = CGPoint(x: Self.midpoint, y: Self.midpoint)
    let oversized = CGSize(width: CGFloat(1).nextUp, height: 1)
    let malformed = CGSize(width: 1, height: CGFloat.nan)
    let negative = CGSize(width: -Self.smallMinimum, height: 1)
    for minimum in [nil, oversized, malformed, negative] {
      let focus = CardScanFocus(minimumSize: minimum)
      #expect(focus.rectangle == nil)
      #expect(focus.point == center)
    }
  }

  @Test
  internal func tapsUsePointFocusIncludingAtTheEdges() throws {
    let edge = CGPoint(x: 1, y: 0)
    let tap = try #require(CardScanFocus(tap: edge))
    #expect(tap.point == edge)
    #expect(tap.rectangle == nil)
    #expect(CardScanFocus(tap: CGPoint(x: CGFloat.nan, y: 0)) == nil)
    #expect(CardScanFocus(tap: CGPoint(x: 0, y: CGFloat(1).nextUp)) == nil)
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics

/// A focus target in normalized capture-device coordinates.
///
/// Exposure follows the same point even when the camera supports area focus.
internal struct CardScanFocus: Sendable {
  /// Start with the central 60% of each axis to keep peripheral detail
  /// from dominating autofocus while allowing imprecise card placement.
  private static let preferredCoverage: CGFloat = 0.6
  private static let frame = CGRect(x: 0, y: 0, width: 1, height: 1)

  internal let point: CGPoint
  internal let rectangle: CGRect?

  /// AVCaptureDevice.focusRectOfInterest requires at least the active
  /// format's minFocusRectOfInterestSize.
  ///
  /// A point-only camera supplies nil.
  internal init(minimumSize: CGSize?) {
    let bounds = Self.frame
    point = CGPoint(x: bounds.midX, y: bounds.midY)
    guard let minimumSize,
      (0...bounds.width).contains(minimumSize.width),
      (0...bounds.height).contains(minimumSize.height)
    else {
      rectangle = nil
      return
    }

    let region = CGRect(
      x: 0, y: 0,
      width: max(Self.preferredCoverage, minimumSize.width),
      height: max(Self.preferredCoverage, minimumSize.height))
    rectangle = region.offsetBy(
      dx: point.x - region.midX, dy: point.y - region.midY)
  }

  /// A tap asks the camera for its default focus area at that point.
  internal init?(tap: CGPoint) {
    guard (0...Self.frame.width).contains(tap.x),
      (0...Self.frame.height).contains(tap.y)
    else { return nil }
    point = tap
    rectangle = nil
  }
}

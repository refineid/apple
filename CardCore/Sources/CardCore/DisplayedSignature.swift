// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The holder's handwritten signature, as the travel-document
/// application stores it (ICAO 9303-10, data group 7).
///
/// DG7 is a template holding a count and that many images. The count
/// is read rather than assumed: the encoding permits several, a
/// Finnish card carries one, and a reader that took the first without
/// looking would be right by luck.
public enum DisplayedSignature {
  /// What a data group said, when it did not say an image.
  public enum Failure: Error, Equatable, Sendable {
    /// The template holds no image.
    case noImage

    /// The bytes are not a DG7 template.
    case notADataGroup

    /// The image is in an encoding this does not carry into a
    /// document.
    case unsupportedImageFormat
  }

  /// An image and what it is encoded as.
  public struct Image: Equatable, Sendable {
    /// The encoded image bytes, exactly as the card stores them.
    public let bytes: Data

    /// Whether those bytes are JPEG, which embeds into a PDF
    /// unchanged.
    public let isJpeg: Bool
  }

  /// Keep the first complete DG7 image.
  ///
  /// The PDF path embeds only JPEG images.
  public static func image(inDataGroup group: Data) throws -> Image {
    let image = try TravelDocumentImage.displayedSignature(group)
    guard image.format == .jpeg else { throw Failure.unsupportedImageFormat }
    return Image(bytes: image.bytes, isJpeg: true)
  }
}

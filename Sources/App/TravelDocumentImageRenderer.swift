// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

/// Apply the same limits to local and paired images before decoding pixels.
internal enum TravelDocumentImageRenderer {
  private static let maximumDimension = 4_096
  private static let maximumBytes = 1_048_576
  private static let copyLifetime: TimeInterval = 120

  internal static func decode(_ image: TravelDocumentImage) -> CGImage? {
    guard image.bytes.count <= maximumBytes,
      let source = CGImageSourceCreateWithData(image.bytes as CFData, nil),
      CGImageSourceGetCount(source) == 1,
      CGImageSourceGetStatus(source) == .statusComplete,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      (1...maximumDimension).contains(width), (1...maximumDimension).contains(height),
      let decoded = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      decoded.width == width, decoded.height == height,
      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    else { return nil }
    return decoded
  }

  /// Copy only rendered pixels.
  ///
  /// Metadata, surrounding records and the
  /// original chip file remain outside the pasteboard.
  internal static func png(_ image: CGImage) -> Data? {
    let output = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        output, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? output as Data : nil
  }

  @MainActor
  internal static func copy(_ image: CGImage) {
    guard let bytes = png(image) else { return }
    #if os(macOS)
      let board = NSPasteboard.general
      board.prepareForNewContents(with: .currentHostOnly)
      guard board.setData(bytes, forType: .png) else { return }
      let generation = board.changeCount
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(copyLifetime))
        if board.changeCount == generation { board.clearContents() }
      }
    #else
      UIPasteboard.general.setItems(
        [[UTType.png.identifier: bytes]],
        options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: copyLifetime)])
    #endif
  }
}

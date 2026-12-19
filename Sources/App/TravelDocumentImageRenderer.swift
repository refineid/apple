// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import ImageIO
import SwiftUI

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

/// Decodes JPEG and JPEG 2000 travel-document images (`EF.DG2` portrait,
/// `EF.DG7` displayed signature) into SwiftUI images via `ImageIO`.
internal enum TravelDocumentImageRenderer {
  /// Decodes raw image bytes into a platform-native SwiftUI `Image`, or nil
  /// when the bytes do not decode.
  internal static func image(from travelImage: TravelDocumentImage) -> Image? {
    guard
      let source = CGImageSourceCreateWithData(travelImage.bytes as CFData, nil),
      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
      return nil
    }
    #if os(macOS)
      return Image(nsImage: NSImage(cgImage: cgImage, size: .zero))
    #else
      return Image(uiImage: UIImage(cgImage: cgImage))
    #endif
  }
}

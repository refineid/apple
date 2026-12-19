// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI
import UniformTypeIdentifiers

/// Exportable file document wrapping a JPEG or JPEG 2000 image extracted from
/// an ICAO Doc 9303 travel document (`EF.DG2` portrait or `EF.DG7` signature).
///
/// Used exclusively for explicit user-initiated Save actions; RefineID never
/// writes travel-document images to disk automatically.
internal struct TravelDocumentImageExport: FileDocument {
  /// Content types accepted by `.fileExporter`.
  internal static var readableContentTypes: [UTType] {
    [.jpeg, Self.jpeg2000Type, .data]
  }

  /// UTType representing ISO/IEC 15444 JPEG 2000 images.
  private static var jpeg2000Type: UTType {
    UTType("public.jpeg-2000") ?? .data
  }

  /// Raw encoded image bytes from the chip.
  internal let bytes: Data

  /// Image wire format (`jpeg` or `jpeg2000`).
  internal let format: TravelDocumentImage.Format

  /// Content type matching ``format``.
  internal var contentType: UTType {
    switch format {
    case .jpeg:
      .jpeg

    case .jpeg2000:
      Self.jpeg2000Type
    }
  }

  /// File extension matching ``format``.
  internal var fileExtension: String {
    switch format {
    case .jpeg:
      "jpg"

    case .jpeg2000:
      "jp2"
    }
  }

  /// Creates an export wrapper for an extracted travel-document image.
  internal init(image: TravelDocumentImage) {
    bytes = image.bytes
    format = image.format
  }

  /// Required `FileDocument` reader initializer (unused for export-only flows).
  internal init(configuration: ReadConfiguration) {
    bytes = configuration.file.regularFileContents ?? Data()
    format = .jpeg
  }

  internal func fileWrapper(configuration _: WriteConfiguration) -> FileWrapper {
    FileWrapper(regularFileWithContents: bytes)
  }
}

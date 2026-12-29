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
    #if os(iOS)
      [.jpeg, Self.jpeg2000Type, Self.codestreamType, .data]
    #else
      [.jpeg, Self.jpeg2000Type, .data]
    #endif
  }

  /// UTType representing ISO/IEC 15444 JPEG 2000 images.
  private static var jpeg2000Type: UTType {
    UTType("public.jpeg-2000") ?? .data
  }

  #if os(iOS)
    private static var codestreamType: UTType {
      UTType(filenameExtension: "j2k", conformingTo: .image) ?? jpeg2000Type
    }

    /// Only the boxed JP2 signature starts with a zero length byte (ITU-T T.800).
    private var isCodestream: Bool { format == .jpeg2000 && bytes.first != 0 }
  #endif

  /// Raw encoded image bytes from the chip.
  internal let bytes: Data

  /// Image wire format (`jpeg` or `jpeg2000`).
  internal let format: TravelDocumentImage.Format

  /// Content type matching ``format``.
  internal var contentType: UTType {
    #if os(iOS)
      if isCodestream { return Self.codestreamType }
    #endif
    return switch format {
    case .jpeg:
      .jpeg

    case .jpeg2000:
      Self.jpeg2000Type
    }
  }

  /// File extension matching ``format``.
  internal var fileExtension: String {
    #if os(iOS)
      if isCodestream { return "j2k" }
    #endif
    return switch format {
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

  /// Builds a lowercase dash-separated export filename:
  /// `<prefix>-<surname>-<given-names>-<document-number>.<ext>`.
  internal static func defaultFilename(
    prefix: String,
    mrz: TravelDocumentMrz?,
    fileExtension: String
  ) -> String {
    var rawParts = [prefix]
    if let mrz {
      rawParts.append(mrz.surname)
      rawParts.append(mrz.givenNames)
      rawParts.append(mrz.documentNumber)
    }
    let tokens = rawParts.flatMap { part in
      part
        .lowercased()
        .split { character in
          !(character.isLetter || character.isNumber)
        }
        .map(String.init)
    }
    let stem = tokens.isEmpty ? prefix.lowercased() : tokens.joined(separator: "-")
    return "\(stem).\(fileExtension)"
  }

  internal func fileWrapper(configuration _: WriteConfiguration) -> FileWrapper {
    FileWrapper(regularFileWithContents: bytes)
  }
}

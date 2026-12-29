// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0
// Usage: Scripts/render-stamp-samples.py [--include-pdf] [output-directory] [rotation-degrees]
// Draw the production stamp through PDFKit on a two-inch square proof.
import AppKit
import Darwin
import Foundation
import PDFKit

enum RenderError: Error {
  case invalidRotation
  case output
  case recovery
  case render
  case usage
}

struct Options {
  let destination: URL
  let includePDF: Bool
  let rotation: Double?

  init() throws {
    var args = CommandLine.arguments.dropFirst().makeIterator()
    let first = args.next()
    includePDF = first == "--include-pdf"
    if let path = includePDF ? args.next() : first {
      guard !path.isEmpty, !path.hasPrefix("-") else { throw RenderError.usage }
      destination = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    } else {
      destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Desktop")
    }
    if let raw = args.next() {
      guard let degrees = Double(raw), degrees.isFinite,
        PdfStampRenderer.rotationDegreesRange.contains(degrees)
      else { throw RenderError.invalidRotation }
      rotation = degrees
    } else {
      rotation = nil
    }
    guard args.next() == nil else { throw RenderError.usage }
  }
}

enum Proof {
  // ISO 32000-1:2008, 8.3.2.3. Default PDF user space uses 72 units per inch.
  static let pointsPerInch = 72
  static let sideInches = 2
  static let pixelsPerInch = 600
  static let side = sideInches * pointsPerInch
  static let pixels = sideInches * pixelsPerInch
  static let box = CGRect(x: 0, y: 0, width: side, height: side)
  static let raster = CGRect(x: 0, y: 0, width: pixels, height: pixels)
}

/// A single-page sample containing a standard font and the original operators.
///
/// ISO 32000-1:2008, 7.3.10, 7.5.4-5 and 7.7.3. Number objects in emission
/// order. Object zero heads the free list. The remaining entries refer to
/// byte offsets in the file, including its header.
struct SamplePDF {
  private enum Object: Int, CaseIterable {
    case catalog = 1
    case pages
    case page
    case font
    case contents

    var reference: String { "\(rawValue) 0 R" }
  }

  private let operators: String

  init(mark: StampMark) throws {
    let center = Int(Proof.box.midX)
    guard mark.reach <= Double(center) else { throw RenderError.render }
    operators = "q 1 0 0 1 \(center) \(center) cm\n" + mark.operators + "Q\n"
  }

  func data() -> Data {
    var document = "\(PdfValues.filePrefix)1.4\n"
    var offsets: [Int] = []
    for object in Object.allCases {
      offsets.append(document.utf8.count)
      document += "\(object.rawValue) 0 obj\n\(body(object))\nendobj\n"
    }
    let tableStart = document.utf8.count
    let entries = offsets.count + 1
    document += "\(PdfValues.xrefKeyword)\n0 \(entries)\n0000000000 65535 f \n"
    for offset in offsets {
      document += String(format: "%010lld 00000 n \n", Int64(offset))
    }
    document +=
      "\(PdfValues.trailerKeyword)\n<< /Size \(entries) /Root \(Object.catalog.reference) >>\n"
    document += "\(PdfValues.startXrefKeyword)\n\(tableStart)\n\(PdfValues.endOfFileMarker)\n"
    return Data(document.utf8)
  }

  private func body(_ object: Object) -> String {
    switch object {
    case .catalog:
      return "<< /Type /Catalog /Pages \(Object.pages.reference) >>"
    case .pages:
      return "<< /Type /Pages /Kids [\(Object.page.reference)] /Count 1 >>"
    case .page:
      return
        "<< /Type /Page /Parent \(Object.pages.reference) /MediaBox [0 0 \(Proof.side) \(Proof.side)] "
        + "/Resources << /Font << /F1 \(Object.font.reference) >> >> /Contents \(Object.contents.reference) >>"
    case .font:
      return
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>"
    case .contents:
      return "<< /Length \(operators.utf8.count) >>\nstream\n\(operators)endstream"
    }
  }
}

struct Sample {
  let name: String
  let pdf: Data
  let png: Data

  init(language: String, degrees: Double) throws {
    let mark = PdfStampRenderer.stampMark(
      locale: Locale(identifier: language), rotationDegrees: degrees)
    name = "signature-stamp-\(language)-tilted"
    pdf = try SamplePDF(mark: mark).data()
    png = try Self.render(pdf)
    print(String(format: "%@: %.2f degrees counterclockwise", language, degrees))
  }

  private static func render(_ pdf: Data) throws -> Data {
    guard let document = PDFDocument(data: pdf), let page = document.page(at: 0),
      page.bounds(for: .mediaBox) == Proof.box,
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Proof.pixels, pixelsHigh: Proof.pixels,
        bitsPerSample: UInt8.bitWidth,
        samplesPerPixel: NSColorSpace.deviceRGB.numberOfColorComponents + 1, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { throw RenderError.render }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    let drawing = context.cgContext
    drawing.setFillColor(NSColor.white.cgColor)
    drawing.fill(Proof.raster)
    let scale = Proof.raster.width / Proof.box.width
    drawing.scaleBy(x: scale, y: scale)
    page.draw(with: .mediaBox, to: drawing)
    bitmap.size = Proof.box.size
    guard let encoded = bitmap.representation(using: .png, properties: [:]) else {
      throw RenderError.render
    }
    return encoded
  }
}

/// Render in memory first and stage every file on the destination volume.
///
/// Keep the original files until all replacements succeed. A failed
/// rollback leaves its recovery directory in place.
struct ProofBatch {
  struct File {
    let name: String
    let bytes: Data
  }

  let files: [File]

  func publish(to folder: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let stage = folder.appendingPathComponent(".stamp-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: stage, withIntermediateDirectories: false)
    var removeStage = true
    defer {
      if removeStage { try? manager.removeItem(at: stage) }
    }
    let backups = stage.appendingPathComponent("previous", isDirectory: true)
    try manager.createDirectory(at: backups, withIntermediateDirectories: false)
    for file in files {
      try file.bytes.write(
        to: stage.appendingPathComponent(file.name), options: .withoutOverwriting)
    }
    // Serialize only the short replacement phase for generators sharing a directory.
    let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard directory >= 0 else { throw RenderError.output }
    defer { close(directory) }
    guard flock(directory, LOCK_EX | LOCK_NB) == 0 else { throw RenderError.output }

    var originals: Set<String> = []
    for file in files {
      let target = folder.appendingPathComponent(file.name)
      do {
        let attributes = try manager.attributesOfItem(atPath: target.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
          throw RenderError.output
        }
      } catch CocoaError.fileReadNoSuchFile {
        continue
      }
      try manager.copyItem(at: target, to: backups.appendingPathComponent(file.name))
      originals.insert(file.name)
    }
    var written: [String] = []
    do {
      for file in files {
        let source = stage.appendingPathComponent(file.name)
        let target = folder.appendingPathComponent(file.name)
        guard rename(source.path, target.path) == 0 else { throw RenderError.output }
        written.append(file.name)
      }
    } catch {
      for name in written.reversed() {
        let target = folder.appendingPathComponent(name)
        let backup = backups.appendingPathComponent(name)
        let status =
          originals.contains(name) ? rename(backup.path, target.path) : unlink(target.path)
        if status != 0 { removeStage = false }
      }
      if !removeStage { throw RenderError.recovery }
      throw error
    }
  }
}

@main
enum RenderStampSamples {
  static func main() {
    do {
      try generate(Options())
    } catch RenderError.usage {
      fail(
        "Usage: Scripts/render-stamp-samples.py [--include-pdf] [output-directory] [rotation-degrees]"
      )
    } catch RenderError.invalidRotation {
      let range = PdfStampRenderer.rotationDegreesRange
      fail("Rotation must be between \(range.lowerBound) and \(range.upperBound) degrees.")
    } catch RenderError.recovery {
      fail(
        "Cannot restore all proofs. Previous files remain in the hidden stamp staging directory.")
    } catch RenderError.render {
      fail("Cannot render a stamp sample.")
    } catch {
      fail("Cannot write the stamp samples.")
    }
  }

  private static func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(EXIT_FAILURE)
  }

  private static func generate(_ options: Options) throws {
    let samples = try ["en", "fi", "sv", "et"].map { language in
      try Sample(
        language: language,
        degrees: options.rotation ?? Double.random(in: PdfStampRenderer.rotationDegreesRange))
    }
    var files: [ProofBatch.File] = []
    for sample in samples {
      files.append(ProofBatch.File(name: sample.name + ".png", bytes: sample.png))
      if options.includePDF {
        files.append(ProofBatch.File(name: sample.name + ".pdf", bytes: sample.pdf))
      }
    }
    try ProofBatch(files: files).publish(to: options.destination)
  }
}

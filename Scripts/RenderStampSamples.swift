// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0
// Usage: Scripts/render-stamp-samples.py [--include-pdf] [output-directory] [rotation-degrees]
// Draw the production stamp through PDFKit on a two-inch square proof.
import AppKit
import Darwin
import Foundation
import PDFKit

enum RenderError: Error {
  case cleanup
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

  // ISO 32000-1, 7.5.2. The proof uses a classic table and PDF 1.4 syntax.
  private static let version = "1.4"
  private let operators: String

  init(mark: StampMark) throws {
    let center = Int(Proof.box.midX)
    guard mark.reach <= Double(center) else { throw RenderError.render }
    operators = "q 1 0 0 1 \(center) \(center) cm\n" + mark.operators + "Q\n"
  }

  func data() -> Data {
    var document = "\(PdfValues.filePrefix)\(Self.version)\n"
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

/// Keep operations relative to the original open directory, even if it is moved.
///
/// A same-volume swap leaves the previous file under the staging name.
/// Refuse links and never remove an entry that has changed identity.
struct ProofBatch {
  struct File {
    let name: String
    let bytes: Data
  }

  private struct Entry {
    let name: String
    let staged: String
    let generated: ino_t
    var previous: ino_t?
    var published = false

    mutating func install(in directory: Int32) throws {
      previous = try ProofBatch.identity(name, in: directory)
      guard try ProofBatch.identity(staged, in: directory) == generated else {
        throw RenderError.output
      }
      let operation = previous == nil ? RENAME_EXCL : RENAME_SWAP
      guard renameatx_np(directory, staged, directory, name, UInt32(operation)) == 0 else {
        throw RenderError.output
      }
      published = true
    }

    mutating func restore(in directory: Int32) throws {
      guard published else { return }
      guard try ProofBatch.identity(name, in: directory) == generated,
        try ProofBatch.identity(staged, in: directory) == previous
      else { throw RenderError.recovery }
      let operation = previous == nil ? RENAME_EXCL : RENAME_SWAP
      guard renameatx_np(directory, name, directory, staged, UInt32(operation)) == 0 else {
        throw RenderError.recovery
      }
      published = false
    }

    func discardStaged(in directory: Int32) throws {
      guard let expected = published ? previous : generated else { return }
      guard try ProofBatch.identity(staged, in: directory) == expected,
        unlinkat(directory, staged, 0) == 0
      else { throw RenderError.cleanup }
    }
  }

  let files: [File]

  private static func identity(_ file: String, in directory: Int32) throws -> ino_t? {
    var info = stat()
    if fstatat(directory, file, &info, AT_SYMLINK_NOFOLLOW) != 0 {
      if errno == ENOENT { return nil }
      throw RenderError.output
    }
    guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
      throw RenderError.output
    }
    return info.st_ino
  }

  func publish(to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard directory >= 0 else { throw RenderError.output }
    defer { close(directory) }
    guard flock(directory, LOCK_EX | LOCK_NB) == 0 else { throw RenderError.output }

    var entries: [Entry] = []
    do {
      for file in files {
        let staged = ".stamp-\(UUID().uuidString)-\(file.name)"
        let descriptor = openat(
          directory, staged, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC,
          mode_t(S_IRUSR | S_IWUSR))
        guard descriptor >= 0 else { throw RenderError.output }
        let stream = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw RenderError.cleanup }
        entries.append(Entry(name: file.name, staged: staged, generated: info.st_ino))
        try stream.write(contentsOf: file.bytes)
        try stream.close()
      }
      for index in entries.indices { try entries[index].install(in: directory) }
    } catch {
      var pendingRecovery = false
      for index in entries.indices.reversed() {
        do {
          try entries[index].restore(in: directory)
          try entries[index].discardStaged(in: directory)
        } catch {
          pendingRecovery = true
        }
      }
      if pendingRecovery { throw RenderError.recovery }
      throw error
    }
    var pendingCleanup = false
    for entry in entries {
      do {
        try entry.discardStaged(in: directory)
      } catch {
        pendingCleanup = true
      }
    }
    if pendingCleanup { throw RenderError.cleanup }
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
    } catch RenderError.cleanup {
      fail("Cannot clean up all hidden .stamp- files in the selected output directory.")
    } catch RenderError.recovery {
      fail("Incomplete recovery. Check hidden .stamp- files in the selected output directory.")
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

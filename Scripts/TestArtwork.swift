#!/usr/bin/env swift
// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0
// Usage: swift Scripts/TestArtwork.swift
// Exercise the command-line renderers with synthetic, temporary input.

import AppKit
import Foundation

struct TestFailure: Error, CustomStringConvertible {
  let description: String

  init(_ message: String) {
    description = message
  }
}

struct Workspace {
  static let marker = "untrusted-option-marker"
  static let scripts = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
  let root: URL

  func run(_ script: String, _ arguments: [String], succeeds: Bool = true) throws {
    let source = Self.scripts.appendingPathComponent(script)
    let command = Process()
    command.executableURL = source
    command.arguments = arguments
    command.environment = ProcessInfo.processInfo.environment.filter {
      $0.key != "STORE_SCREENSHOT_WALLPAPER"
    }
    let log = root.appendingPathComponent("output.log")
    try Data().write(to: log)
    let stream = try FileHandle(forWritingTo: log)
    defer { try? stream.close() }
    command.standardOutput = stream
    command.standardError = stream
    try command.run()
    command.waitUntilExit()
    let output = try String(contentsOf: log, encoding: .utf8)
    guard !output.contains(Self.marker)
    else { throw TestFailure("Unexpected option value in \(script) output") }
    guard command.terminationReason == .exit, (command.terminationStatus == 0) == succeeds
    else { throw TestFailure("Unexpected exit from \(script)") }
  }
}

enum RenderedScreenshot {
  private static let edgeInset = 24
  // Detect the six primary and secondary color bands across color profiles.
  private static let channelMidpoint: CGFloat = 0.5
  private static let backgroundGreen: CGFloat = 0.35
  static let wallpaperColor = NSColor(srgbRed: 0, green: backgroundGreen, blue: 0, alpha: 1)

  private static func matches(_ pixel: NSColor?, _ reference: NSColor) -> Bool {
    guard let rgb = pixel?.usingColorSpace(.sRGB),
      let expected = reference.usingColorSpace(.sRGB)
    else { return false }
    func sameChannel(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool {
      (lhs > channelMidpoint) == (rhs > channelMidpoint)
    }
    return sameChannel(rgb.redComponent, expected.redComponent)
      && sameChannel(rgb.greenComponent, expected.greenComponent)
      && sameChannel(rgb.blueComponent, expected.blueComponent)
  }

  private static func hasWallpaper(_ bitmap: NSBitmapImageRep) -> Bool {
    guard let corner = bitmap.colorAt(x: 0, y: bitmap.pixelsHigh - 1)?.usingColorSpace(.sRGB)
    else { return false }
    let tolerance: CGFloat = 0.08
    return abs(corner.greenComponent - backgroundGreen) <= tolerance
      && corner.redComponent < tolerance && corner.blueComponent < tolerance
  }

  // Detect light text over a colored background without comparing glyph rasterization.
  static func hasText(_ bitmap: NSBitmapImageRep, around row: Int) -> Bool {
    let gridSpacing = 8
    let minimumSamples = 10
    var hits = 0
    for y in stride(from: row - edgeInset, through: row + edgeInset, by: gridSpacing) {
      for x in stride(from: 0, to: bitmap.pixelsWide, by: gridSpacing)
      where matches(bitmap.colorAt(x: x, y: y), .white) {
        hits += 1
        if hits >= minimumSamples { return true }
      }
    }
    return false
  }

  static func check(_ folder: URL, device: StoreCases.Device, language: StoreCases.Language) throws
  {
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    guard names.sorted() == [device.first, "02-documents.png"] else {
      throw TestFailure("Unexpected store file set for \(device.folder)")
    }
    for name in names {
      let image = try Data(contentsOf: folder.appendingPathComponent(name))
      let bounds = CGRect(x: 0, y: 0, width: device.canvas.width, height: device.canvas.height)
      let main = name == device.first
      let top = main ? device.top.main : device.top.documents
      let bottom = main ? device.bottom.main : device.bottom.documents
      let caption = main ? device.rows.main : device.rows.documents
      let stripe = main ? language.colors.main : language.colors.documents
      let x = Int(bounds.midX)
      guard let bitmap = NSBitmapImageRep(data: image),
        bitmap.pixelsWide == device.canvas.width, bitmap.pixelsHigh == device.canvas.height,
        bitmap.bitsPerSample == UInt8.bitWidth, !bitmap.hasAlpha,
        matches(bitmap.colorAt(x: x, y: top + edgeInset), stripe),
        !matches(bitmap.colorAt(x: x, y: top - edgeInset), stripe),
        matches(bitmap.colorAt(x: x, y: device.canvas.height - top), .black),
        matches(bitmap.colorAt(x: x, y: bottom - edgeInset), .white),
        !matches(bitmap.colorAt(x: x, y: bottom + edgeInset), .white),
        hasWallpaper(bitmap),
        hasText(bitmap, around: device.rows.title), hasText(bitmap, around: caption)
      else { throw TestFailure("Unexpected image for \(language.locale) \(device.folder) \(name)") }
    }
  }

}

/// Output expectations from Metadata/screenshots/README.md, independent
/// of the renderer's platform and catalog definitions.
enum StoreCases {
  typealias Canvas = (width: Int, height: Int)
  typealias CopyRows = (title: Int, main: Int, documents: Int)
  typealias Pair<Value> = (main: Value, documents: Value)
  typealias Device = (
    folder: String, canvas: Canvas, captures: Pair<String>, first: String, top: Pair<Int>,
    bottom: Pair<Int>, rows: CopyRows, crop: Int?
  )
  struct Language {
    let locale: String
    let suffix: String
    let colors: Pair<NSColor>
  }

  // Screen edges in the reference renders of the synthetic pixel grids.
  // The main title wraps in portrait. The document title fits on one line.
  private static let desktopTop: Pair<Int> = (main: 395, documents: 395)
  private static let phoneTop: Pair<Int> = (main: 820, documents: 740)
  private static let tabletTop: Pair<Int> = (main: 995, documents: 935)
  private static let desktopBottom: Pair<Int> = (main: 1745, documents: 1745)
  private static let phoneBottom: Pair<Int> = (main: 2546, documents: 2466)
  private static let tabletBottom: Pair<Int> = (main: 2212, documents: 2152)
  private static let desktopCopy: CopyRows = (title: 200, main: 305, documents: 305)
  private static let phoneCopy: CopyRows = (title: 300, main: 550, documents: 460)
  private static let tabletCopy: CopyRows = (title: 360, main: 675, documents: 555)
  private static let nativeCrop = (phone: 1920, tablet: 1340)
  private static let desktopCanvas: Canvas = (width: 2880, height: 1800)
  private static let phoneCanvas: Canvas = (width: 1290, height: 2796)
  private static let tabletCanvas: Canvas = (width: 2048, height: 2732)
  static let mac: Device = (
    folder: "APP_DESKTOP", canvas: desktopCanvas,
    captures: (main: "window-card", documents: "window-signing"), first: "01-authentication.png",
    top: desktopTop, bottom: desktopBottom, rows: desktopCopy, crop: nil
  )
  static let phone: Device = (
    folder: "APP_IPHONE_67", canvas: phoneCanvas,
    captures: (main: "iphone-main", documents: "iphone-documents"), first: "01-app-main.png",
    top: phoneTop, bottom: phoneBottom, rows: phoneCopy, crop: nativeCrop.phone
  )
  static let tablet: Device = (
    folder: "APP_IPAD_PRO_3GEN_129", canvas: tabletCanvas,
    captures: (main: "ipad-main", documents: "ipad-documents"), first: "01-main.png",
    top: tabletTop, bottom: tabletBottom, rows: tabletCopy, crop: nativeCrop.tablet
  )
  static let english = Language(locale: "en-US", suffix: "en", colors: (.green, .magenta))
  static let languages = [
    Language(locale: "fi", suffix: "fi", colors: (.red, .cyan)), english,
    Language(locale: "sv", suffix: "sv", colors: (.blue, .yellow)),
  ]
  static let generator = "generate-store-screenshots.swift"

  // Use a different top stripe on every source. A bottom crop loses the stripe.
  static func sample(_ device: Device, color: NSColor, solid: Bool = false) throws -> Data {
    guard let ink = color.usingColorSpace(.sRGB),
      let rgb = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: device.canvas.width, height: device.canvas.height,
        bitsPerComponent: UInt8.bitWidth,
        bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw TestFailure("Could not allocate a synthetic capture") }
    let bounds = CGRect(x: 0, y: 0, width: device.canvas.width, height: device.canvas.height)
    context.setFillColor(ink.cgColor)
    context.fill(bounds)
    if !solid {
      // The visible part has a colored top, a dark middle and a white
      // lower edge. Stretching the whole source exposes extra color.
      let stripeFraction: CGFloat = 0.2
      let bottomBand: CGFloat = 80
      let visible = bounds.divided(
        atDistance: CGFloat(device.crop ?? device.canvas.height), from: .maxYEdge
      ).slice
      let lower = visible.divided(atDistance: bottomBand, from: .minYEdge)
      let middle = lower.remainder.divided(
        atDistance: bounds.height * stripeFraction, from: .maxYEdge)
      context.setFillColor(NSColor.black.cgColor)
      context.fill(middle.remainder)
      context.setFillColor(NSColor.white.cgColor)
      context.fill(lower.slice)
    }
    guard let pixels = context.makeImage(),
      let data = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:])
    else { throw TestFailure("Could not create a synthetic capture") }
    return data
  }

  static func prepare(_ device: Device, _ language: Language, in assets: URL) throws {
    let labels = device.captures
    let colors = language.colors
    for (prefix, color) in [(labels.main, colors.main), (labels.documents, colors.documents)] {
      try autoreleasepool {
        let image = try sample(device, color: color)
        try image.write(to: assets.appendingPathComponent("\(prefix)-\(language.suffix).png"))
      }
    }
  }

  static func checkSelection(in work: Workspace, wallpaper: URL) throws {
    let root = work.root.appendingPathComponent("selection")
    let assets = root.appendingPathComponent("assets")
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    try prepare(phone, english, in: assets)
    try work.run(
      generator,
      [
        "--platform", "ios", "--locale", "en-US", "--wallpaper", wallpaper.path,
        "--output-dir", root.path,
      ])
    let folder = root.appendingPathComponent(english.locale)
    guard
      try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        == ["assets", english.locale],
      try FileManager.default.contentsOfDirectory(atPath: folder.path) == [phone.folder]
    else { throw TestFailure("Unexpected locale or platform in selected output") }
    try RenderedScreenshot.check(
      folder.appendingPathComponent(phone.folder), device: phone, language: english)
  }

  static func checkPreservation(in work: Workspace, assets: URL, wallpaper: URL) throws {
    var saved = [URL: Data]()
    for language in languages {
      for device in [mac, phone, tablet] {
        let folder = work.root.appendingPathComponent(language.locale)
          .appendingPathComponent(device.folder)
        for name in [device.first, "02-documents.png"] {
          let file = folder.appendingPathComponent(name)
          let marker = Data("\(language.locale) \(device.folder) \(name)".utf8)
          try marker.write(to: file)
          saved[file] = marker
        }
      }
    }
    let all = ["--output-dir", work.root.path, "--locale", "all", "--platform", "all"]
    let explicit = all + ["--wallpaper", wallpaper.path]
    func reject(_ options: [String]) throws {
      try work.run(generator, options, succeeds: false)
      for (file, marker) in saved {
        guard try Data(contentsOf: file) == marker else {
          throw TestFailure("Invalid input replaced a previous output")
        }
      }
    }

    let intact = try Data(contentsOf: wallpaper)
    let local = assets.appendingPathComponent("golden-gate-dark.png")
    try intact.dropLast().write(to: wallpaper)
    try reject(explicit)
    try intact.dropLast().write(to: local)
    try reject(all)
    try intact.write(to: wallpaper)
    try intact.write(to: local)

    // Damage only the IEND checksum, preserving the original chunk length.
    let last = assets.appendingPathComponent("window-signing-sv.png")
    var bytes = try Data(contentsOf: last)
    guard let checksumByte = bytes.popLast() else { throw TestFailure("Empty input") }
    bytes.append(~checksumByte)
    try bytes.write(to: last)
    try reject(all)
    _ = bytes.popLast()
    bytes.append(checksumByte)
    try bytes.write(to: last)
    try sample(phone, color: .green).write(
      to: assets.appendingPathComponent("ipad-documents-sv.png"))
    try reject(explicit)
  }

  static func run(in work: Workspace) throws {
    let assets = work.root.appendingPathComponent("assets")
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    let wallpaper = assets.appendingPathComponent("wallpaper.png")
    try sample(mac, color: RenderedScreenshot.wallpaperColor, solid: true).write(to: wallpaper)
    try checkSelection(in: work, wallpaper: wallpaper)
    let options = ["--output-dir", work.root.path, "--wallpaper", wallpaper.path]
    for device in [mac, phone, tablet] {
      for language in languages { try prepare(device, language, in: assets) }
    }
    try work.run(generator, options + ["--\(Workspace.marker)"], succeeds: false)
    try work.run(generator, options + ["--\(Workspace.marker)", "value"], succeeds: false)
    try work.run(generator, options + ["--platform", Workspace.marker], succeeds: false)
    try work.run(generator, options + ["--locale", Workspace.marker], succeeds: false)
    try work.run(generator, options + ["--output-dir"], succeeds: false)
    try work.run(generator, options + ["--output-dir", "-h"], succeeds: false)
    let selected = options + ["--platform", "ios"]
    let second = assets.appendingPathComponent("iphone-documents-fi.png")
    let original = try Data(contentsOf: second)
    try original.dropLast().write(to: second)
    try work.run(generator, selected, succeeds: false)
    guard !FileManager.default.fileExists(atPath: work.root.appendingPathComponent("fi").path)
    else { throw TestFailure("Wrote a partial batch with a damaged capture") }
    try sample(tablet, color: .green).write(to: second)
    try work.run(generator, selected, succeeds: false)
    try original.write(to: second)

    let obstruction = work.root.appendingPathComponent("fi")
    try Data().write(to: obstruction)
    try work.run(generator, selected, succeeds: false)
    try FileManager.default.removeItem(at: obstruction)
    try work.run(generator, options + ["--locale", "all", "--platform", "all"])
    for language in languages {
      for device in [mac, phone, tablet] {
        try autoreleasepool {
          try RenderedScreenshot.check(
            work.root.appendingPathComponent(language.locale).appendingPathComponent(device.folder),
            device: device, language: language)
        }
      }
    }
    try checkPreservation(in: work, assets: assets, wallpaper: wallpaper)
    print("Store screenshot checks passed")
  }
}

enum IconCases {
  static let generator = "generate-icon.swift"
  static let bundle = "Sources/App/AppIcon.icon"
  static let pixels = 4000

  static func run(in work: Workspace) throws {
    let output = work.root.appendingPathComponent("icons")
    try work.run(generator, [], succeeds: false)
    try work.run(generator, [output.path, Workspace.marker], succeeds: false)
    try work.run(generator, [output.path])
    try checkLayers(in: work, output: output)
    try work.run(generator, ["--slack", output.path])
    let directory = output.appendingPathComponent("Metadata/slack")
    let solid = "slack-icon-4000x4000.png"
    let shaded = "slack-icon-gradient-4000x4000.png"
    let vector = "slack-icon.svg"
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    guard Set(files) == Set([solid, shaded, vector]) else {
      throw TestFailure("Unexpected workspace artwork set")
    }
    for name in files {
      try autoreleasepool {
        let data = try Data(contentsOf: directory.appendingPathComponent(name))
        let bitmap: NSBitmapImageRep
        if name == vector {
          bitmap = try rasterize(data)
        } else if let image = NSBitmapImageRep(data: data) {
          bitmap = image
        } else {
          throw TestFailure("Invalid workspace PNG")
        }
        try checkRendering(bitmap, gradient: name == shaded)
      }
    }
    print("App and workspace icon checks passed")
  }

  private static func checkLayers(in work: Workspace, output: URL) throws {
    let original = Workspace.scripts.deletingLastPathComponent().appendingPathComponent(bundle)
    let target = output.appendingPathComponent(bundle)
    let assets = target.appendingPathComponent("Assets")
    let manager = FileManager.default
    let layers = ["layer-card.svg", "layer-chip.svg"]
    guard try manager.contentsOfDirectory(atPath: assets.path).sorted() == layers else {
      throw TestFailure("Unexpected app icon layer set")
    }
    for path in ["icon.json"] + layers.map({ "Assets/\($0)" }) {
      let expected = try Data(contentsOf: original.appendingPathComponent(path))
      guard try Data(contentsOf: target.appendingPathComponent(path)) == expected else {
        throw TestFailure("Generated app icon differs from the checked-in document")
      }
    }
    let marker = Data("preserve".utf8)
    let extra = assets.appendingPathComponent("other.svg")
    try marker.write(to: extra)
    try work.run(generator, [output.path])
    guard try Data(contentsOf: extra) == marker else { throw TestFailure("Deleted unrelated file") }

    let card = assets.appendingPathComponent("layer-card.svg")
    let document = target.appendingPathComponent("icon.json")
    try marker.write(to: card)
    try manager.removeItem(at: document)
    try manager.createSymbolicLink(at: document, withDestinationURL: extra)
    try work.run(generator, [output.path], succeeds: false)
    guard try Data(contentsOf: card) == marker, try Data(contentsOf: extra) == marker else {
      throw TestFailure("Replaced previous layers or followed a link")
    }

    try manager.removeItem(at: document)
    let moved = output.appendingPathComponent("previous")
    try manager.moveItem(at: assets, to: moved)
    try manager.createSymbolicLink(at: assets, withDestinationURL: moved)
    try work.run(generator, [output.path], succeeds: false)
    guard try Data(contentsOf: moved.appendingPathComponent("layer-card.svg")) == marker,
      !manager.fileExists(atPath: document.path)
    else { throw TestFailure("Followed a linked asset directory") }
  }

  private static func rasterize(_ data: Data) throws -> NSBitmapImageRep {
    let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
    guard let vector = NSImage(data: data), vector.size == bounds.size,
      let rgb = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: UInt8.bitWidth,
        bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw TestFailure("Invalid workspace SVG") }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    vector.draw(in: bounds, from: .zero, operation: .copy, fraction: 1)
    guard let result = context.makeImage() else { throw TestFailure("Cannot render workspace SVG") }
    return NSBitmapImageRep(cgImage: result)
  }

  private static func checkRendering(_ image: NSBitmapImageRep, gradient: Bool) throws {
    // Measured positions in the reference square workspace PNG. The two
    // horizontal contacts must meet the ring on opposite sides of its center.
    let center = (x: 1367, y: 2000)
    let band = (upper: 1883, lower: 2117)
    let contrast: CGFloat = 0.2
    func pixel(_ x: Int, _ y: Int) -> NSColor? {
      image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
    }
    guard image.pixelsWide == pixels, image.pixelsHigh == pixels,
      let top = pixel(0, 0), let bottom = pixel(0, pixels - 1),
      top.blueComponent > top.greenComponent, top.alphaComponent == 1,
      gradient ? top.blueComponent > bottom.blueComponent : top == bottom,
      let metal = pixel(center.x, center.y),
      let upper = pixel(center.x, band.upper), let lower = pixel(center.x, band.lower),
      metal.redComponent > metal.blueComponent + contrast,
      metal.greenComponent > max(upper.greenComponent, lower.greenComponent) + contrast
    else { throw TestFailure("Unexpected workspace colors or chip placement") }
  }
}

do {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: root) }
  let workspace = Workspace(root: root)
  try IconCases.run(in: workspace)
  try StoreCases.run(in: workspace)
} catch {
  FileHandle.standardError.write(Data("Artwork checks failed. \(error)\n".utf8))
  exit(EXIT_FAILURE)
}

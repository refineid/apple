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
  let root: URL

  func run(_ script: String, _ arguments: [String], succeeds: Bool = true) throws {
    let source = URL(fileURLWithPath: CommandLine.arguments[0])
      .deletingLastPathComponent().appendingPathComponent(script)
    let command = Process()
    command.executableURL = source
    command.arguments = arguments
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

/// Output expectations from Metadata/screenshots/README.md, independent
/// of the renderer's platform and catalog definitions.
enum StoreCases {
  typealias Canvas = (width: Int, height: Int)
  typealias Pair<Value> = (main: Value, documents: Value)
  typealias Device = (
    folder: String, canvas: Canvas, captures: Pair<String>, first: String, top: Pair<Int>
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
  private static let edgeInset = 24
  // Detect the six primary and secondary color bands across color profiles.
  private static let channelMidpoint: CGFloat = 0.5
  private static let desktopCanvas: Canvas = (width: 2880, height: 1800)
  private static let phoneCanvas: Canvas = (width: 1290, height: 2796)
  private static let tabletCanvas: Canvas = (width: 2048, height: 2732)
  static let mac: Device = (
    folder: "APP_DESKTOP", canvas: desktopCanvas,
    captures: (main: "window-card", documents: "window-signing"), first: "01-authentication.png",
    top: desktopTop
  )
  static let phone: Device = (
    folder: "APP_IPHONE_67", canvas: phoneCanvas,
    captures: (main: "iphone-main", documents: "iphone-documents"), first: "01-app-main.png",
    top: phoneTop
  )
  static let tablet: Device = (
    folder: "APP_IPAD_PRO_3GEN_129", canvas: tabletCanvas,
    captures: (main: "ipad-main", documents: "ipad-documents"), first: "01-main.png", top: tabletTop
  )
  static let english = Language(locale: "en-US", suffix: "en", colors: (.green, .magenta))
  static let languages = [
    Language(locale: "fi", suffix: "fi", colors: (.red, .cyan)), english,
    Language(locale: "sv", suffix: "sv", colors: (.blue, .yellow)),
  ]
  static let generator = "generate-store-screenshots.swift"

  // Use a different top stripe on every source. A bottom crop loses the stripe.
  static func sample(_ device: Device, color: NSColor) throws -> Data {
    guard let ink = color.usingColorSpace(.sRGB),
      let rgb = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: device.canvas.width, height: device.canvas.height,
        bitsPerComponent: UInt8.bitWidth,
        bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw TestFailure("Could not allocate a synthetic capture") }
    let bounds = CGRect(x: 0, y: 0, width: device.canvas.width, height: device.canvas.height)
    let stripeFraction: CGFloat = 0.2
    let stripe = bounds.divided(atDistance: bounds.height * stripeFraction, from: .maxYEdge)
    context.setFillColor(NSColor.black.cgColor)
    context.fill(bounds)
    context.setFillColor(ink.cgColor)
    context.fill(stripe.slice)
    guard let pixels = context.makeImage(),
      let data = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:])
    else { throw TestFailure("Could not create a synthetic capture") }
    return data
  }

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

  static func check(_ folder: URL, device: Device, language: Language) throws {
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    guard names.sorted() == [device.first, "02-documents.png"] else {
      throw TestFailure("Unexpected store file set for \(device.folder)")
    }
    for name in names {
      let image = try Data(contentsOf: folder.appendingPathComponent(name))
      let bounds = CGRect(x: 0, y: 0, width: device.canvas.width, height: device.canvas.height)
      let main = name == device.first
      let top = main ? device.top.main : device.top.documents
      let stripe = main ? language.colors.main : language.colors.documents
      let x = Int(bounds.midX)
      guard let bitmap = NSBitmapImageRep(data: image),
        bitmap.pixelsWide == device.canvas.width, bitmap.pixelsHigh == device.canvas.height,
        bitmap.bitsPerSample == UInt8.bitWidth, !bitmap.hasAlpha,
        matches(bitmap.colorAt(x: x, y: top + edgeInset), stripe),
        !matches(bitmap.colorAt(x: x, y: top - edgeInset), stripe),
        matches(bitmap.colorAt(x: x, y: device.canvas.height - top), .black)
      else { throw TestFailure("Unexpected image for \(language.locale) \(device.folder) \(name)") }
    }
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
    try check(folder.appendingPathComponent(phone.folder), device: phone, language: english)
  }

  static func run(in work: Workspace) throws {
    let assets = work.root.appendingPathComponent("assets")
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    let wallpaper = assets.appendingPathComponent("wallpaper.png")
    try sample(mac, color: .black).write(to: wallpaper)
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
          try check(
            work.root.appendingPathComponent(language.locale).appendingPathComponent(device.folder),
            device: device, language: language)
        }
      }
    }
    print("Store screenshot checks passed")
  }
}

do {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: root) }
  let workspace = Workspace(root: root)
  try StoreCases.run(in: workspace)
} catch {
  FileHandle.standardError.write(Data("Artwork checks failed. \(error)\n".utf8))
  exit(EXIT_FAILURE)
}

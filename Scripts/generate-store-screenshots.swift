#!/usr/bin/env swift
// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0
// Compose opaque App Store screenshots from local demonstration captures.
// Usage: swift Scripts/generate-store-screenshots.swift --help
import AVFoundation
import Cocoa
import ImageIO
import UniformTypeIdentifiers
import zlib

struct CompositionError: Error, CustomStringConvertible {
  let description: String

  init(_ message: String) {
    description = message
  }
}

/// Output contracts from Metadata/screenshots/README.md.
///
/// The release manager
/// checks these independently before the files can be submitted.
enum Platform: String, CaseIterable {
  case ios
  case ipad
  case macos

  typealias Canvas = (display: String, width: Int, height: Int)
  private static let desktop: Canvas = (display: "APP_DESKTOP", width: 2880, height: 1800)
  private static let phone: Canvas = (display: "APP_IPHONE_67", width: 1290, height: 2796)
  private static let tablet: Canvas = (display: "APP_IPAD_PRO_3GEN_129", width: 2048, height: 2732)

  var canvas: Canvas {
    switch self {
    case .macos: Self.desktop
    case .ios: Self.phone
    case .ipad: Self.tablet
    }
  }

  var bounds: CGRect {
    CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
  }

  func captureName(for screen: Screen, language: String) -> String {
    let prefix: String
    switch (self, screen) {
    case (.macos, .authentication): prefix = "window-card"
    case (.macos, .documents): prefix = "window-signing"
    case (.ios, .authentication): prefix = "iphone-main"
    case (.ios, .documents): prefix = "iphone-documents"
    case (.ipad, .authentication): prefix = "ipad-main"
    case (.ipad, .documents): prefix = "ipad-documents"
    }
    return "\(prefix)-\(language).png"
  }

  func filename(for screen: Screen) -> String {
    guard screen == .authentication else { return "02-documents.png" }
    switch self {
    case .macos: return "01-authentication.png"
    case .ios: return "01-app-main.png"
    case .ipad: return "01-main.png"
    }
  }
}

enum Screen: CaseIterable {
  case authentication
  case documents
}

/// The title and subtitle sizes are part of the typography of each
/// translation.
///
/// Measuring the typeset lines determines the layout.
struct Copy {
  typealias Sizes = (mac: CGFloat, phone: CGFloat, tablet: CGFloat)
  static let documentHeading: Sizes = (mac: 76, phone: 108, tablet: 136)
  static let loginHeading: Sizes = (mac: 76, phone: 94, tablet: 126)
  static let compactLoginHeading: Sizes = (mac: 68, phone: 94, tablet: 116)
  static let shortCaption: Sizes = (mac: 40, phone: 64, tablet: 74)
  static let regularCaption: Sizes = (mac: 40, phone: 58, tablet: 74)
  static let compactCaption: Sizes = (mac: 40, phone: 58, tablet: 68)

  let title: String
  let desktopCaption: String
  let mobileCaption: String
  let heading: Sizes
  let caption: Sizes
}

enum StoreLocale: String, CaseIterable {
  case english = "en-US"
  case finnish = "fi"
  case swedish = "sv"

  var language: String { self == .english ? "en" : rawValue }

  func copy(for screen: Screen) -> Copy {
    switch (self, screen) {
    case (.finnish, .authentication):
      Copy(
        title: "Tunnistaudu henkilökortilla verkkopalveluihin",
        desktopCaption: "Liitä kortinlukija Maciin.",
        mobileCaption: "Voit käyttää myös puhelinta langattomana kortinlukijana.",
        heading: Copy.loginHeading, caption: Copy.compactCaption)
    case (.finnish, .documents):
      Copy(
        title: "Allekirjoita asiakirjoja",
        desktopCaption: "Luo hyväksyttyjä sähköisiä allekirjoituksia.",
        mobileCaption: "Luo ja tarkasta hyväksyttyjä sähköisiä allekirjoituksia.",
        heading: Copy.documentHeading, caption: Copy.compactCaption)
    case (.english, .authentication):
      Copy(
        title: "Log in to web services with your identity card",
        desktopCaption: "Connect a card reader to your Mac.",
        mobileCaption: "You can also use your phone as a wireless card reader.",
        heading: Copy.compactLoginHeading, caption: Copy.regularCaption)
    case (.english, .documents):
      Copy(
        title: "Sign documents",
        desktopCaption: "Create qualified electronic signatures.",
        mobileCaption: "Create and verify qualified electronic signatures.",
        heading: Copy.documentHeading, caption: Copy.shortCaption)
    case (.swedish, .authentication):
      Copy(
        title: "Identifiera dig till e-tjänster med identitetskort",
        desktopCaption: "Anslut en kortläsare till din Mac.",
        mobileCaption: "Du kan även använda telefonen som trådlös kortläsare.",
        heading: Copy.compactLoginHeading, caption: Copy.regularCaption)
    case (.swedish, .documents):
      Copy(
        title: "Underteckna dokument",
        desktopCaption: "Skapa kvalificerade elektroniska underskrifter.",
        mobileCaption: "Skapa och granska kvalificerade elektroniska underskrifter.",
        heading: Copy.documentHeading, caption: Copy.compactCaption)
    }
  }
}

struct Options {
  static let usage = """
    Usage: swift Scripts/generate-store-screenshots.swift [options]
      --platform macos|ios|ipad|all   Default all
      --locale fi|en-US|sv|all        Default fi
      --output-dir path               Directory containing assets/ and the outputs
      --wallpaper path                Override background image or video
      -h, --help                      Show usage
    """

  var locales: [StoreLocale] = [.finnish]
  var platforms = Platform.allCases
  var output: URL
  var wallpaper: String?

  var assets: URL { output.appendingPathComponent("assets") }

  init() throws {
    let repositoryRoot = URL(fileURLWithPath: CommandLine.arguments[0])
      .resolvingSymlinksInPath()
      .deletingLastPathComponent().deletingLastPathComponent()
    var directory = stat()
    guard stat(repositoryRoot.path, &directory) == 0 else {
      throw CompositionError("Could not identify repository directory")
    }
    output = FileManager.default.temporaryDirectory
      .appendingPathComponent("refineid-apple-cache-\(getuid())")
      .appendingPathComponent("\(directory.st_dev)-\(directory.st_ino)")
      .appendingPathComponent("store-screenshots/output")
    wallpaper = ProcessInfo.processInfo.environment["STORE_SCREENSHOT_WALLPAPER"]
    var args = CommandLine.arguments.dropFirst().makeIterator()
    while let option = args.next() {
      if option == "-h" || option == "--help" {
        print(Self.usage)
        exit(EXIT_SUCCESS)
      }
      guard let value = args.next(), !value.isEmpty, value != "-h", !value.hasPrefix("--") else {
        throw CompositionError("Missing value for an option")
      }
      switch option {
      case "--locale":
        if value == "all" {
          locales = StoreLocale.allCases
        } else if let locale = StoreLocale(rawValue: value) {
          locales = [locale]
        } else {
          throw CompositionError("Unsupported locale")
        }
      case "--platform":
        if value == "all" {
          platforms = Platform.allCases
        } else if let platform = Platform(rawValue: value) {
          platforms = [platform]
        } else {
          throw CompositionError("Unsupported platform")
        }
      case "--output-dir":
        output = URL(fileURLWithPath: value, isDirectory: true)
      case "--wallpaper":
        wallpaper = value
      default:
        throw CompositionError("Unknown argument")
      }
    }
  }
}

/// Capture inputs are complete PNGs.
///
/// Portrait crops use the native pixel grid requested from the simulator.
struct Capture {
  let image: NSImage
  let size: CGSize

  init(url: URL, platform: Platform) throws {
    guard let bytes = try? Data(contentsOf: url),
      let pixels = PNG.decode(bytes)
    else { throw CompositionError("Missing or unreadable capture \(url.lastPathComponent)") }
    size = CGSize(width: pixels.width, height: pixels.height)
    guard platform == .macos || size == platform.bounds.size else {
      throw CompositionError("Wrong screen dimensions for \(url.lastPathComponent)")
    }
    image = NSImage(cgImage: pixels, size: size)
  }

}

enum PNG {
  static func decode(_ bytes: Data) -> CGImage? {
    guard
      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      CGImageSourceGetType(source) == UTType.png.identifier as CFString,
      Self.hasCompleteChunks(bytes),
      CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
      let pixels = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    else { return nil }
    return pixels
  }

  /// ImageIO can recover part of a truncated image and still report success.
  ///
  /// Require intact chunks through the final IEND before decoding. ImageIO
  /// identifies the PNG signature and decodes the pixels. W3C PNG 3rd ed.
  /// sections 5.2, 5.3, 5.5 and 11.2.4 (https://www.w3.org/TR/png-3/).
  private static func hasCompleteChunks(_ data: Data) -> Bool {
    let signatureBytes = 8
    let endType = Data("IEND".utf8)
    let wordBytes = MemoryLayout<UInt32>.size
    let overhead = wordBytes + endType.count + wordBytes
    var remainder = data.dropFirst(signatureBytes)
    while remainder.count >= overhead {
      let length = remainder.prefix(wordBytes).reduce(0) { ($0 << UInt8.bitWidth) | Int($1) }
      guard length <= Int(Int32.max), length <= remainder.count - overhead else { return false }
      remainder = remainder.dropFirst(wordBytes)
      let checked = remainder.prefix(endType.count + length)
      remainder = remainder.dropFirst(checked.count)
      let expected = remainder.prefix(wordBytes).reduce(UInt32.zero) {
        ($0 << UInt8.bitWidth) | UInt32($1)
      }
      let checksum = checked.withUnsafeBytes { bytes in
        crc32(0, bytes.bindMemory(to: Bytef.self).baseAddress, uInt(bytes.count))
      }
      guard checksum == expected else { return false }
      remainder = remainder.dropFirst(wordBytes)
      if checked.starts(with: endType) { return length == 0 && remainder.isEmpty }
    }
    return false
  }
}

func background(at url: URL) async -> NSImage? {
  guard FileManager.default.fileExists(atPath: url.path) else { return nil }
  switch url.pathExtension.lowercased() {
  case "mov", "mp4":
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    guard let first = try? await generator.image(at: .zero) else { return nil }
    return NSImage(cgImage: first.image, size: .zero)
  default:
    guard let bytes = try? Data(contentsOf: url) else { return nil }
    if url.pathExtension.lowercased() == "png"
      || CGImageSourceCreateWithData(bytes as CFData, nil).flatMap(CGImageSourceGetType)
        == UTType.png.identifier as CFString
    {
      guard let pixels = PNG.decode(bytes) else { return nil }
      return NSImage(cgImage: pixels, size: .zero)
    }
    guard let image = NSImage(data: bytes), image.isValid,
      image.size.width > 0, image.size.height > 0
    else { return nil }
    return image
  }
}

func loadWallpaper(_ options: Options) async throws -> NSImage? {
  let local = options.assets.appendingPathComponent("golden-gate-dark.png")
  let selected: URL?
  if let path = options.wallpaper, !path.isEmpty {
    selected = URL(fileURLWithPath: path)
  } else {
    selected = FileManager.default.fileExists(atPath: local.path) ? local : nil
  }
  if let selected {
    guard let image = await background(at: selected) else {
      throw CompositionError("Cannot read the requested wallpaper")
    }
    return image
  }
  let aerials = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/com.apple.wallpaper/aerials/videos")
  let candidates = [
    aerials.appendingPathComponent("C6AECFD2-A365-4504-9E2C-F86343F9421F.mov"),
    aerials.appendingPathComponent("731140AB-82EF-47B5-B62C-285BA7E112FD.mov"),
    URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sonoma.heic"),
  ]
  for candidate in candidates {
    if let image = await background(at: candidate) { return image }
  }
  return nil
}

/// Art direction in Documentation/app-store-screenshots.md, expressed in
/// canvas pixels.
enum Palette {
  typealias Components = (red: CGFloat, green: CGFloat, blue: CGFloat)
  static let veil: Components = (red: 0.05, green: 0.06, blue: 0.10)
  static let bezel: Components = (red: 0.12, green: 0.12, blue: 0.14)
  static let rim: Components = (red: 0.32, green: 0.33, blue: 0.36)
  static let fallback: (red: UInt8, green: UInt8, blue: UInt8) = (red: 28, green: 28, blue: 30)
  static let desktopCaption: CGFloat = 0.84
  static let mobileCaption: CGFloat = 0.88
  static let rimOpacity: CGFloat = 0.85
  static let shadowOpacity: CGFloat = 0.65
  static let edgeOpacity: CGFloat = 0.25
  static let veilMidpoint: CGFloat = 0.45

  static var solid: NSColor {
    let full = CGFloat(UInt8.max)
    return NSColor(
      calibratedRed: CGFloat(fallback.red) / full,
      green: CGFloat(fallback.green) / full, blue: CGFloat(fallback.blue) / full, alpha: 1)
  }

  static func color(_ rgb: Components, alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
  }
}

extension CGRect {
  /// Fit a window or fill the backdrop while preserving the original aspect ratio.
  func centered(_ size: CGSize, scale: CGFloat) -> CGRect {
    let width = size.width * scale
    let height = size.height * scale
    let target = CGRect(x: 0, y: 0, width: width, height: height)
    return target.offsetBy(dx: midX - target.midX, dy: midY - target.midY)
  }
}

func drawBackdrop(
  _ wallpaper: NSImage?, platform: Platform, context: CGContext,
  colorSpace: CGColorSpace
) throws {
  let frame = platform.bounds
  guard let wallpaper else {
    Palette.solid.setFill()
    context.fill(frame)
    return
  }
  let scale = max(frame.width / wallpaper.size.width, frame.height / wallpaper.size.height)
  wallpaper.draw(in: frame.centered(wallpaper.size, scale: scale))

  let desktop: (top: CGFloat, middle: CGFloat) = (top: 0.82, middle: 0.35)
  let mobile: (top: CGFloat, middle: CGFloat) = (top: 0.90, middle: 0.50)
  let opacity = platform == .macos ? desktop : mobile
  let colors = [opacity.top, opacity.middle, 0].map {
    Palette.color(Palette.veil, alpha: $0).cgColor
  }
  guard
    let gradient = CGGradient(
      colorsSpace: colorSpace, colors: colors as CFArray, locations: [0, Palette.veilMidpoint, 1])
  else { throw CompositionError("Cannot create the wallpaper gradient") }
  let depth: CGFloat
  switch platform {
  case .macos: depth = frame.height
  case .ios: depth = Phone.veilDepth
  case .ipad: depth = Tablet.veilDepth
  }
  context.drawLinearGradient(
    gradient, start: CGPoint(x: frame.midX, y: frame.maxY),
    end: CGPoint(x: frame.midX, y: frame.maxY - depth), options: [])
}

/// Measure and draw with the same width, font and line breaking.
struct TextBlock {
  let text: NSString
  let attributes: [NSAttributedString.Key: Any]
  let frame: CGRect
  let wraps: Bool

  init(
    _ value: String, in bounds: CGRect, top: CGFloat, inset: CGFloat,
    font: NSFont, ink: NSColor, reservedHeight: CGFloat? = nil
  ) throws {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineBreakMode = .byWordWrapping
    let styleAttributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: ink, .paragraphStyle: style,
    ]
    let column = bounds.insetBy(dx: inset, dy: 0)
    let measured = (value as NSString).boundingRect(
      with: CGSize(width: column.width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: styleAttributes)
    let height = reservedHeight ?? ceil(measured.height)
    guard ceil(measured.height) <= height, top >= height else {
      throw CompositionError("Text does not fit its reserved area")
    }
    self.text = value as NSString
    attributes = styleAttributes
    frame = CGRect(x: column.minX, y: top - height, width: column.width, height: height)
    wraps = measured.height > ceil(NSLayoutManager().defaultLineHeight(for: font))
  }

  func draw() {
    text.draw(in: frame, withAttributes: attributes)
  }
}

/// Keep window placement fixed across Mac slides, even with a short caption.
enum Desktop {
  static let topMargin: CGFloat = 150
  static let title = (inset: 120.0, height: 110.0)
  static let caption = (inset: 180.0, height: 100.0)
  static let captionGap: CGFloat = 20
  static let windowGap: CGFloat = 10
  static let horizontalMargin: CGFloat = 150
  static let bottomMargin: CGFloat = 50
  static let maximumCaptureScale: CGFloat = 2.05

  static func draw(copy: Copy, capture: Capture) throws {
    let frame = Platform.macos.bounds
    let heading = try TextBlock(
      copy.title, in: frame, top: frame.maxY - topMargin,
      inset: title.inset, font: .systemFont(ofSize: copy.heading.mac, weight: .bold),
      ink: .white, reservedHeight: title.height)
    let subtitle = try TextBlock(
      copy.desktopCaption, in: frame, top: heading.frame.minY - captionGap,
      inset: caption.inset, font: .systemFont(ofSize: copy.caption.mac, weight: .medium),
      ink: NSColor(calibratedWhite: Palette.desktopCaption, alpha: 1),
      reservedHeight: caption.height)
    let column = frame.insetBy(dx: horizontalMargin, dy: 0)
    let slot = CGRect(
      x: column.minX, y: bottomMargin, width: column.width,
      height: subtitle.frame.minY - windowGap - bottomMargin)
    // Keep an extra gap for the captured window's own shadow.
    let scale = min(
      maximumCaptureScale, slot.width / capture.size.width,
      (slot.height - windowGap) / capture.size.height)
    guard scale > 0 else { throw CompositionError("No room for the captured window") }
    heading.draw()
    subtitle.draw()
    capture.image.draw(in: slot.centered(capture.size, scale: scale))
  }
}

/// Documented portrait layouts.
///
/// Each crop is measured in the source
/// screen's native pixels. The two bottom anchors preserve the spacing
/// between the caption and device for a single or wrapped headline.
protocol Portrait {
  static var platform: Platform { get }
  static var topMargin: CGFloat { get }
  static var titleInset: CGFloat { get }
  static var captionInset: CGFloat { get }
  static var captionGap: (single: CGFloat, wrapped: CGFloat) { get }
  static var screenBottom: (single: CGFloat, wrapped: CGFloat) { get }
  static var cropHeight: CGFloat { get }
  static var screenWidth: CGFloat { get }
  static var cornerRadius: CGFloat { get }
  static var bezelWidth: CGFloat { get }
  static var shadowBlur: CGFloat { get }
  static var shadowDrop: CGFloat { get }
  static var veilDepth: CGFloat { get }
  static var fontSize: KeyPath<Copy.Sizes, CGFloat> { get }
}

enum Phone: Portrait {
  static let platform = Platform.ios
  static let topMargin: CGFloat = 236
  static let titleInset: CGFloat = 50
  static let captionInset: CGFloat = 60
  static let captionGap: (single: CGFloat, wrapped: CGFloat) = (single: 64, wrapped: 56)
  static let screenBottom: (single: CGFloat, wrapped: CGFloat) = (single: 330, wrapped: 250)
  static let cropHeight: CGFloat = 1920
  static let screenWidth: CGFloat = 1160
  static let cornerRadius: CGFloat = 56
  static let bezelWidth: CGFloat = 8
  static let shadowBlur: CGFloat = 50
  static let shadowDrop: CGFloat = 22
  static let veilDepth: CGFloat = 1150
  static let fontSize: KeyPath<Copy.Sizes, CGFloat> = \Copy.Sizes.phone
}

enum Tablet: Portrait {
  static let platform = Platform.ipad
  static let topMargin: CGFloat = 280
  static let titleInset: CGFloat = 80
  static let captionInset: CGFloat = 100
  static let captionGap: (single: CGFloat, wrapped: CGFloat) = (single: 72, wrapped: 64)
  static let screenBottom: (single: CGFloat, wrapped: CGFloat) = (single: 580, wrapped: 520)
  static let cropHeight: CGFloat = 1340
  static let screenWidth: CGFloat = 1860
  static let cornerRadius: CGFloat = 44
  static let bezelWidth: CGFloat = 10
  static let shadowBlur: CGFloat = 55
  static let shadowDrop: CGFloat = 24
  static let veilDepth: CGFloat = 1300
  static let fontSize: KeyPath<Copy.Sizes, CGFloat> = \Copy.Sizes.tablet
}

extension Portrait {
  static func draw(copy: Copy, capture: Capture, context: CGContext) throws {
    let frame = platform.bounds
    let heading = try TextBlock(
      copy.title, in: frame, top: frame.maxY - topMargin,
      inset: titleInset, font: .systemFont(ofSize: copy.heading[keyPath: fontSize], weight: .bold),
      ink: .white)
    let gap = heading.wraps ? captionGap.wrapped : captionGap.single
    let subtitle = try TextBlock(
      copy.mobileCaption, in: frame, top: heading.frame.minY - gap,
      inset: captionInset,
      font: .systemFont(ofSize: copy.caption[keyPath: fontSize], weight: .medium),
      ink: NSColor(calibratedWhite: Palette.mobileCaption, alpha: 1))
    let source = CGRect(
      x: 0, y: capture.size.height - cropHeight,
      width: capture.size.width, height: cropHeight)
    let targetHeight = screenWidth * (source.height / source.width)
    let bottom = heading.wraps ? screenBottom.wrapped : screenBottom.single
    let target = CGRect(x: 0, y: bottom, width: screenWidth, height: targetHeight)
    let screen = target.offsetBy(dx: frame.midX - target.midX, dy: 0)
    let bezel = screen.insetBy(dx: -bezelWidth, dy: -bezelWidth)
    guard source.minY >= 0, frame.contains(bezel), bezel.maxY < subtitle.frame.minY
    else {
      throw CompositionError("The device would cover its caption or extend beyond the canvas")
    }
    heading.draw()
    subtitle.draw()
    drawDevice(capture, source: source, screen: screen, bezel: bezel, context: context)
  }

  private static func drawDevice(
    _ capture: Capture, source: CGRect, screen: CGRect,
    bezel: CGRect, context: CGContext
  ) {
    let rimExpansion: CGFloat = 6
    let highlightWidth: CGFloat = 1.5
    let screenEdgeStrokeWidth: CGFloat = 1
    let radius = cornerRadius + rimExpansion
    let rim = NSBezierPath(roundedRect: bezel, xRadius: radius, yRadius: radius)
    context.saveGState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: Palette.shadowOpacity)
    shadow.shadowBlurRadius = shadowBlur
    shadow.shadowOffset = NSSize(width: 0, height: -shadowDrop)
    shadow.set()
    Palette.color(Palette.bezel).setFill()
    rim.fill()
    context.restoreGState()

    context.saveGState()
    rim.lineWidth = highlightWidth
    Palette.color(Palette.rim, alpha: Palette.rimOpacity).setStroke()
    rim.stroke()
    context.restoreGState()

    context.saveGState()
    let clipped = NSBezierPath(roundedRect: screen, xRadius: cornerRadius, yRadius: cornerRadius)
    clipped.addClip()
    capture.image.draw(in: screen, from: source, operation: .copy, fraction: 1)
    NSColor(calibratedWhite: 0, alpha: Palette.edgeOpacity).setStroke()
    clipped.lineWidth = screenEdgeStrokeWidth
    clipped.stroke()
    context.restoreGState()
  }
}

struct Screenshot {
  let destination: URL
  let png: Data

  init(
    options: Options, platform: Platform, locale: StoreLocale, screen: Screen,
    colorSpace: CGColorSpace, wallpaper: NSImage?
  ) throws {
    let source = platform.captureName(for: screen, language: locale.language)
    let capture = try Capture(
      url: options.assets.appendingPathComponent(source), platform: platform)
    guard
      let context = CGContext(
        data: nil, width: platform.canvas.width, height: platform.canvas.height,
        bitsPerComponent: UInt8.bitWidth, bytesPerRow: 0, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw CompositionError("Could not allocate the screenshot canvas") }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    try drawBackdrop(wallpaper, platform: platform, context: context, colorSpace: colorSpace)
    let copy = locale.copy(for: screen)
    switch platform {
    case .macos: try Desktop.draw(copy: copy, capture: capture)
    case .ios: try Phone.draw(copy: copy, capture: capture, context: context)
    case .ipad: try Tablet.draw(copy: copy, capture: capture, context: context)
    }
    guard let image = context.makeImage(),
      let encoded = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CompositionError("Could not encode the screenshot") }
    png = encoded
    destination = options.output.appendingPathComponent(locale.rawValue)
      .appendingPathComponent(platform.canvas.display)
      .appendingPathComponent(platform.filename(for: screen))
  }

  func write() throws {
    let name = destination.lastPathComponent
    do {
      try FileManager.default.createDirectory(
        at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      try png.write(to: destination, options: .atomic)
      print("Wrote \(name)")
    } catch {
      throw CompositionError("Cannot write \(name)")
    }
  }
}

func compose(_ options: Options, wallpaper: NSImage?) throws {
  guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
    throw CompositionError("sRGB is unavailable")
  }
  // Validate and render the entire requested batch before replacing any file.
  var finished: [Screenshot] = []
  for locale in options.locales {
    for platform in options.platforms {
      for screen in Screen.allCases {
        let image = try autoreleasepool {
          try Screenshot(
            options: options, platform: platform, locale: locale, screen: screen,
            colorSpace: colorSpace, wallpaper: wallpaper)
        }
        finished.append(image)
      }
    }
  }
  for image in finished { try image.write() }
}

do {
  let options = try Options()
  let wallpaper = try await loadWallpaper(options)
  try compose(options, wallpaper: wallpaper)
} catch {
  FileHandle.standardError.write(Data("Screenshot composition failed. \(error)\n".utf8))
  exit(EXIT_FAILURE)
}

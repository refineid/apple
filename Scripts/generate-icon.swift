#!/usr/bin/env swift
// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0
// Usage: Scripts/generate-icon.swift <repo-root> | --slack [output-root]
// The workspace export writes the two PNGs and a vector master under Metadata/slack.
// Generates the flat layers and document in Sources/App/AppIcon.icon.
// Icon Composer applies glass, shadows and the background gradient.

import AppKit
import CoreGraphics
import Foundation

enum ArtworkError: Error {
  case output
  case render
  case usage
}

struct Asset {
  let path: String
  let data: Data

  init(_ path: String, _ text: String) {
    self.path = path
    data = Data(text.utf8)
  }

  init(_ path: String, data: Data) {
    self.path = path
    self.data = data
  }

  /// Validate the complete destination set before replacing individual files.
  ///
  /// The root belongs to the caller. Refuse links below it and leave files
  /// outside the generated set alone.
  static func write(_ assets: [Self], in root: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    var destinations: [URL] = []
    for asset in assets {
      var folder = root
      let parts = asset.path.split(separator: "/")
      for part in parts.dropLast() {
        folder.appendPathComponent(String(part), isDirectory: true)
        if let kind = try itemType(at: folder) {
          guard kind == .typeDirectory else { throw ArtworkError.output }
        } else {
          try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        }
      }
      let file = root.appendingPathComponent(asset.path)
      if let kind = try itemType(at: file), kind != .typeRegular { throw ArtworkError.output }
      destinations.append(file)
    }
    for (asset, destination) in zip(assets, destinations) {
      try asset.data.write(to: destination, options: .atomic)
      print("Wrote \(asset.path)")
    }
  }

  private static func itemType(at url: URL) throws -> FileAttributeType? {
    do {
      let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
      guard let type = attributes[.type] as? FileAttributeType else { throw ArtworkError.output }
      return type
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    }
  }
}

struct Panel {
  let frame: CGRect
  let radius: Int

  func path(inset: CGFloat = 0) -> CGPath {
    let curve = CGFloat(radius) - inset
    return CGPath(
      roundedRect: frame.insetBy(dx: inset, dy: inset),
      cornerWidth: curve, cornerHeight: curve, transform: nil)
  }

  func svg(inset: CGFloat = 0, _ attributes: String = "") -> String {
    func coordinate(_ value: CGFloat) -> String {
      value == value.rounded() ? String(Int(value)) : String(Double(value))
    }
    let box = frame.insetBy(dx: inset, dy: inset)
    let origin = "x=\"\(coordinate(box.minX))\" y=\"\(coordinate(box.minY))\""
    let dimensions = "width=\"\(coordinate(box.width))\" height=\"\(coordinate(box.height))\""
    let tail = attributes.isEmpty ? "" : " " + attributes
    return "<rect \(origin) \(dimensions) rx=\"\(coordinate(CGFloat(radius) - inset))\"\(tail)/>"
  }
}

// Icon Composer's point space is the 1024-pixel master, with whole-pixel
// layer coordinates. A flipped SVG group keeps all design coordinates y-up.
let canvas = 1024
let board = CGRect(x: 0, y: 0, width: canvas, height: canvas)
let cardSize = (width: 700, height: 440)
let cardCorner = 45
let cardBounds = CGRect(x: 0, y: 0, width: cardSize.width, height: cardSize.height)
let card = Panel(
  frame: cardBounds.offsetBy(dx: board.midX - cardBounds.midX, dy: board.midY - cardBounds.midY),
  radius: cardCorner)
let contact = (left: 240, bottom: 520, width: 150, height: 120)
let contactCorner = 35
let chip = Panel(
  frame: CGRect(x: contact.left, y: contact.bottom, width: contact.width, height: contact.height),
  radius: contactCorner)
let chipIconOffset = (right: 35, down: 75)

// The ring meets both band lines. Each dot sits halfway between a band
// and its edge. Mirror the upper band about the pad's horizontal axis.
let cx = Int(chip.frame.midX)
let cy = Int(chip.frame.midY)
let chipLeft = Int(chip.frame.minX)
let chipRight = Int(chip.frame.maxX)
let chipBottom = Int(chip.frame.minY)
let chipTop = Int(chip.frame.maxY)
let ringRadius = 30
let bandTop = cy + ringRadius
let bandBottom = cy - ringRadius
let upperBand = CGRect(x: chipLeft, y: bandTop, width: contact.width, height: chipTop - bandTop)
let dotGap = Int(upperBand.midY) - cy
let dotRadius = 5
let dome = (outer: 40, control: 30, inner: 10)
let chipEngraveWidth = 6

// Color definitions are shared by Icon Composer, SVG and Core Graphics.
// Our blue approximates the colorimetry in Finnish decree 827/1993,
// section 3. The other colors are artwork choices.
enum Palette {
  typealias Components = (red: UInt8, green: UInt8, blue: UInt8)

  static let blue: Components = (red: 19, green: 68, blue: 131)
  static let fieldTop: Components = (red: 31, green: 90, blue: 166)
  static let fieldBottom: Components = (red: 16, green: 60, blue: 118)
  static let paper: Components = (red: .max, green: .max, blue: .max)
  static let gold: Components = (red: 217, green: 185, blue: 107)
  static let etch: Components = (red: 119, green: 96, blue: 47)
  static let highlightGold: Components = (red: 224, green: 196, blue: 122)
  static let shadedGold: Components = (red: 205, green: 172, blue: 96)

  static let middle: (red: CGFloat, green: CGFloat, blue: CGFloat) = (0.97, 0.98, 0.99)
  static let bottom: (red: CGFloat, green: CGFloat, blue: CGFloat) = (0.91, 0.94, 0.97)
  static let deepShadow: (red: CGFloat, green: CGFloat, blue: CGFloat) = (0, 0.05, 0.15)
  static let softShadow: (red: CGFloat, green: CGFloat, blue: CGFloat) = (0.1, 0.15, 0.2)
}

struct Ink {
  let rgb: (red: CGFloat, green: CGFloat, blue: CGFloat)

  var hex: String {
    func byte(_ value: CGFloat) -> Int { Int((value * CGFloat(UInt8.max)).rounded()) }
    return String(format: "#%02X%02X%02X", byte(rgb.red), byte(rgb.green), byte(rgb.blue))
  }

  var composer: String {
    String(format: "extended-srgb:%.5f,%.5f,%.5f,%.5f", rgb.red, rgb.green, rgb.blue, CGFloat(1))
  }

  init(_ rgb: Palette.Components) {
    let full = CGFloat(UInt8.max)
    self.rgb = (CGFloat(rgb.red) / full, CGFloat(rgb.green) / full, CGFloat(rgb.blue) / full)
  }

  init(normalized components: (red: CGFloat, green: CGFloat, blue: CGFloat)) {
    rgb = components
  }

  func color(alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
  }
}

func disk(atX x: Int, y: Int, radius: Int) -> CGRect {
  CGRect(x: x, y: y, width: 0, height: 0)
    .insetBy(dx: -CGFloat(radius), dy: -CGFloat(radius))
}

func circle(cx: Int, cy: Int, radius: Int, fill: String) -> String {
  "<circle cx=\"\(cx)\" cy=\"\(cy)\" r=\"\(radius)\" fill=\"\(fill)\" stroke=\"none\"/>"
}

// Wraps pretty-printed, already-indented body lines in the SVG document and
// the y-up flip group.
func layer(_ body: [String]) -> String {
  var lines = ["<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(canvas) \(canvas)\">"]
  lines.append("<g transform=\"matrix(1,0,0,-1,0,\(canvas))\">")
  lines.append(contentsOf: body)
  lines.append("</g>")
  lines.append("</svg>")
  return lines.joined(separator: "\n") + "\n"
}

// Each segment has the same control points in the vector layers and raster export.
enum Segment {
  case dome(from: (x: Int, y: Int), control: Int, to: (x: Int, y: Int))
  case horizontal(from: Int, to: Int, y: Int)
  case ring
  case vertical(from: Int, to: Int, x: Int)

  var path: String {
    switch self {
    case .horizontal(let start, let end, let y): return "M \(start) \(y) H \(end)"
    case .vertical(let start, let end, let x): return "M \(x) \(start) V \(end)"
    case .dome(let start, let control, let end):
      return "M \(start.x) \(start.y) Q \(control) \(end.y) \(end.x) \(end.y)"
    case .ring:
      let arc = "A \(ringRadius) \(ringRadius) 0 1 0"
      return
        "M \(cx - ringRadius) \(cy) \(arc) \(cx + ringRadius) \(cy) \(arc) \(cx - ringRadius) \(cy)"
    }
  }

  func add(to context: CGContext) {
    switch self {
    case .horizontal(let start, let end, let y):
      context.move(to: CGPoint(x: start, y: y))
      context.addLine(to: CGPoint(x: end, y: y))
    case .vertical(let start, let end, let x):
      context.move(to: CGPoint(x: x, y: start))
      context.addLine(to: CGPoint(x: x, y: end))
    case .dome(let start, let control, let end):
      context.move(to: CGPoint(x: start.x, y: start.y))
      context.addQuadCurve(to: CGPoint(x: end.x, y: end.y), control: CGPoint(x: control, y: end.y))
    case .ring:
      context.addEllipse(in: disk(atX: cx, y: cy, radius: ringRadius))
    }
  }
}

let dotCenters = [cy + dotGap, cy - dotGap]
let corners: [Segment] = [(bandTop, chipTop), (bandBottom, chipBottom)].flatMap { band, edge in
  [
    Segment.dome(
      from: (cx - dome.outer, band), control: cx - dome.control, to: (cx - dome.inner, edge)),
    Segment.dome(
      from: (cx + dome.outer, band), control: cx + dome.control, to: (cx + dome.inner, edge)),
  ]
}
let engraving: [(label: String, segments: [Segment])] = [
  (
    "two full-width horizontal band lines (top, bottom)",
    [
      .horizontal(from: chipLeft, to: chipRight, y: bandTop),
      .horizontal(from: chipLeft, to: chipRight, y: bandBottom),
    ]
  ),
  ("central contact ring: two half-arcs back to the start point", [.ring]),
  (
    "short verticals joining each card edge to the ring (top, bottom)",
    [
      .vertical(from: chipTop, to: bandTop, x: cx),
      .vertical(from: bandBottom, to: chipBottom, x: cx),
    ]
  ),
  ("four corner dome arcs, band line to card edge, mirrored on both axes", corners),
  (
    "mid contact lines from each card edge to the ring (left, right)",
    [
      .horizontal(from: chipLeft, to: cx - ringRadius, y: cy),
      .horizontal(from: cx + ringRadius, to: chipRight, y: cy),
    ]
  ),
]

func contacts(fill: String, rounded: Bool = false) -> [String] {
  let pad = chip.svg()
  let stroke = rounded ? " stroke-linecap=\"round\" stroke-linejoin=\"round\"" : ""
  var body = [
    "\t<defs>",
    "\t\t<clipPath id=\"pad\">",
    "\t\t\t\(pad)",
    "\t\t</clipPath>",
    "\t</defs>",
    "\t<!-- gold contact pad -->",
    "\t" + chip.svg("fill=\"\(fill)\""),
    "\t<g clip-path=\"url(#pad)\" fill=\"none\" stroke=\"\(Ink(Palette.etch).hex)\" stroke-width=\"\(chipEngraveWidth)\"\(stroke)>",
  ]
  for feature in engraving {
    let path = feature.segments.map(\.path).joined(separator: " ")
    body.append("\t\t<!-- \(feature.label) -->")
    body.append("\t\t<path d=\"\(path)\"/>")
  }
  body.append("\t\t<!-- the pad edge, on top of the engraving -->")
  body.append("\t\t\(pad)")
  body.append("\t\t<!-- index dots, one centred in each band zone -->")
  for center in dotCenters {
    body.append("\t\t" + circle(cx: cx, cy: center, radius: dotRadius, fill: Ink(Palette.etch).hex))
  }
  body.append("\t</g>")
  return body
}

let iconJson = """
  {
    "fill" : {
      "automatic-gradient" : "\(Ink(Palette.blue).composer)"
    },
    "groups" : [
      {
        "layers" : [
          {
            "glass" : true,
            "hidden" : false,
            "image-name" : "layer-chip.svg",
            "name" : "chip",
            "position" : {
              "scale" : 1,
              "translation-in-points" : [
                \(chipIconOffset.right),
                \(chipIconOffset.down)
              ]
            }
          },
          {
            "glass" : true,
            "hidden" : false,
            "image-name" : "layer-card.svg",
            "name" : "card"
          }
        ],
        "shadow" : {
          "kind" : "neutral",
          "opacity" : 0.5
        },
        "translucency" : {
          "enabled" : true,
          "value" : 0.5
        }
      }
    ],
    "supported-platforms" : {
      "squares" : "shared"
    }
  }
  """

func appArtwork() -> [Asset] {
  let bundle = "Sources/App/AppIcon.icon"
  let cardLayer = layer([
    "\t<!-- the card body -->", "\t" + card.svg("fill=\"\(Ink(Palette.paper).hex)\""),
  ])
  return [
    Asset("\(bundle)/Assets/layer-card.svg", cardLayer),
    Asset("\(bundle)/Assets/layer-chip.svg", layer(contacts(fill: Ink(Palette.gold).hex))),
    Asset("\(bundle)/icon.json", iconJson),
  ]
}

// Workspace exports use high-resolution pixels. Keep the master x position
// of the composed chip and center it vertically on the flat card.
struct WorkspaceIcon {
  struct Shadow {
    let ink: Ink
    let opacity: CGFloat
    let drop: CGFloat
    let blur: CGFloat

    func apply(to context: CGContext) {
      // Core Graphics shadows use device coordinates.
      let offset = CGSize(width: 0, height: -drop)
      context.setShadow(offset: offset, blur: blur, color: ink.color(alpha: opacity))
    }

    func filter(_ name: String) -> String {
      // SVG filter dimensions are in the master viewBox. Use half the pixel blur
      // for a visually similar Gaussian deviation in the SVG.
      let deviation = blur / WorkspaceIcon.scale * WorkspaceIcon.sigmaPerBlur
      return """
        <filter id="\(name)" filterUnits="userSpaceOnUse" x="0" y="0" width="\(canvas)" height="\(canvas)" color-interpolation-filters="sRGB">
          <feDropShadow dx="0" dy="\(drop / WorkspaceIcon.scale)" stdDeviation="\(deviation)" flood-color="\(ink.hex)" flood-opacity="\(opacity)"/>
        </filter>
        """
    }
  }

  static let pixels = 4000
  static let scale = CGFloat(pixels) / board.width
  static let chipDrop = cy - Int(card.frame.midY)
  static let cardShadowStyle: (opacity: CGFloat, drop: CGFloat, blur: CGFloat) = (0.38, 60, 140)
  static let chipShadowStyle: (opacity: CGFloat, drop: CGFloat, blur: CGFloat) = (0.18, 12, 24)
  static let sigmaPerBlur: CGFloat = 0.5
  static let highlightOpacity: CGFloat = 0.75
  static let highlightWidth: CGFloat = 6
  static let highlightInset: CGFloat = 1
  static let paperMiddle: CGFloat = 0.6
  static let cardShadow = Shadow(
    ink: Ink(normalized: Palette.deepShadow),
    opacity: cardShadowStyle.opacity, drop: cardShadowStyle.drop, blur: cardShadowStyle.blur)
  static let chipShadow = Shadow(
    ink: Ink(normalized: Palette.softShadow),
    opacity: chipShadowStyle.opacity, drop: chipShadowStyle.drop, blur: chipShadowStyle.blur)

  let colorSpace: CGColorSpace

  init() throws {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw ArtworkError.render }
    colorSpace = space
  }

  func files() throws -> [Asset] {
    let name = "Metadata/slack/slack-icon"
    let dimensions = "\(Self.pixels)x\(Self.pixels)"
    return [
      Asset("\(name)-\(dimensions).png", data: try render(gradient: false)),
      Asset("\(name)-gradient-\(dimensions).png", data: try render(gradient: true)),
      Asset("\(name).svg", svg()),
    ]
  }

  private func gradient(
    _ context: CGContext, in frame: CGRect,
    top: Ink, bottom: Ink, middle: Ink? = nil
  ) throws {
    let inks = [top, middle, bottom].compactMap { $0?.color() }
    let stops: [CGFloat] = middle == nil ? [0, 1] : [0, Self.paperMiddle, 1]
    guard let fill = CGGradient(colorsSpace: colorSpace, colors: inks as CFArray, locations: stops)
    else { throw ArtworkError.render }
    context.drawLinearGradient(
      fill, start: CGPoint(x: frame.midX, y: frame.maxY),
      end: CGPoint(x: frame.midX, y: frame.minY), options: [])
  }

  private func render(gradient shaded: Bool) throws -> Data {
    guard
      let context = CGContext(
        data: nil, width: Self.pixels, height: Self.pixels, bitsPerComponent: UInt8.bitWidth,
        bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw ArtworkError.render }
    context.scaleBy(x: Self.scale, y: Self.scale)
    if shaded {
      try gradient(context, in: board, top: Ink(Palette.fieldTop), bottom: Ink(Palette.fieldBottom))
    } else {
      context.setFillColor(Ink(Palette.blue).color())
      context.fill(board)
    }
    try drawCard(context)
    context.translateBy(x: CGFloat(chipIconOffset.right), y: -CGFloat(Self.chipDrop))
    try drawChip(context)
    guard let image = context.makeImage(),
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw ArtworkError.render }
    return data
  }

  private func drawCard(_ context: CGContext) throws {
    let paper = Ink(Palette.paper)
    context.saveGState()
    Self.cardShadow.apply(to: context)
    context.setFillColor(paper.color())
    context.addPath(card.path())
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(card.path())
    context.clip()
    try gradient(
      context, in: card.frame, top: paper, bottom: Ink(normalized: Palette.bottom),
      middle: Ink(normalized: Palette.middle))
    context.addPath(card.path(inset: Self.highlightInset / Self.scale))
    context.setStrokeColor(paper.color(alpha: Self.highlightOpacity))
    context.setLineWidth(Self.highlightWidth / Self.scale)
    context.strokePath()
    context.restoreGState()
  }

  private func drawChip(_ context: CGContext) throws {
    context.saveGState()
    Self.chipShadow.apply(to: context)
    context.setFillColor(Ink(Palette.gold).color())
    context.addPath(chip.path())
    context.fillPath()
    context.restoreGState()
    context.addPath(chip.path())
    context.clip()
    try gradient(
      context, in: chip.frame,
      top: Ink(Palette.highlightGold), bottom: Ink(Palette.shadedGold))
    context.setLineWidth(CGFloat(chipEngraveWidth))
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setStrokeColor(Ink(Palette.etch).color())
    for feature in engraving {
      for segment in feature.segments { segment.add(to: context) }
      context.strokePath()
    }
    context.setFillColor(Ink(Palette.etch).color())
    for center in dotCenters {
      context.fillEllipse(in: disk(atX: cx, y: center, radius: dotRadius))
    }
    context.addPath(chip.path())
    context.strokePath()
  }

  private func svg() -> String {
    let paper = Ink(Palette.paper).hex
    let flip = "matrix(1,0,0,-1,0,\(canvas))"
    let bands = contacts(fill: "url(#gold)", rounded: true).joined(separator: "\n")
    // The chip's layer is flipped into y-up coordinates. Reverse the gold
    // gradient with it so the light edge is on top in both exports.
    return """
      <?xml version="1.0" encoding="UTF-8"?>
      <!-- Copyright 2026 Petri Koistinen. SPDX-License-Identifier: Apache-2.0 -->
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(canvas) \(canvas)" width="\(Self.pixels)" height="\(Self.pixels)">
      <defs>
        <linearGradient id="glass" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" stop-color="\(paper)"/>
          <stop offset="\(Self.paperMiddle)" stop-color="\(Ink(normalized: Palette.middle).hex)"/>
          <stop offset="1" stop-color="\(Ink(normalized: Palette.bottom).hex)"/>
        </linearGradient>
        <linearGradient id="gold" x1="0" y1="1" x2="0" y2="0">
          <stop offset="0" stop-color="\(Ink(Palette.highlightGold).hex)"/>
          <stop offset="1" stop-color="\(Ink(Palette.shadedGold).hex)"/>
        </linearGradient>
        \(Self.cardShadow.filter("card-shadow"))
        \(Self.chipShadow.filter("chip-shadow"))
        <clipPath id="card-edge">\(card.svg())</clipPath>
      </defs>
      <rect width="\(canvas)" height="\(canvas)" fill="\(Ink(Palette.blue).hex)"/>
      \(card.svg("fill=\"url(#glass)\" filter=\"url(#card-shadow)\""))
      \(card.svg(inset: Self.highlightInset / Self.scale, "clip-path=\"url(#card-edge)\" fill=\"none\" stroke=\"\(paper)\" stroke-opacity=\"\(Self.highlightOpacity)\" stroke-width=\"\(Self.highlightWidth / Self.scale)\""))
      <g transform="translate(\(chipIconOffset.right),\(Self.chipDrop))" filter="url(#chip-shadow)">
        <g transform="\(flip)">
        \(bands)
        </g>
      </g>
      </svg>
      """
  }
}

do {
  var args = CommandLine.arguments.dropFirst().makeIterator()
  let first = args.next()
  let workspace = first == "--slack"
  let root = workspace ? args.next() ?? "." : first
  guard let path = root, !path.isEmpty, !path.hasPrefix("-"), args.next() == nil
  else { throw ArtworkError.usage }
  let assets = workspace ? try WorkspaceIcon().files() : appArtwork()
  try Asset.write(assets, in: URL(fileURLWithPath: path, isDirectory: true))
} catch ArtworkError.usage {
  FileHandle.standardError.write(
    Data("Usage: generate-icon.swift <repo-root> | --slack [output-root]\n".utf8))
  exit(EXIT_FAILURE)
} catch {
  FileHandle.standardError.write(Data("Cannot generate the requested artwork.\n".utf8))
  exit(EXIT_FAILURE)
}

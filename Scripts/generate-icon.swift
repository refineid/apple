#!/usr/bin/env swift
// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0
// Usage: Scripts/generate-icon.swift <repo-root>
// Generates the flat layers and document in Sources/App/AppIcon.icon.
// Icon Composer applies glass, shadows and the background gradient.

import CoreGraphics
import Foundation

enum ArtworkError: Error {
  case output
  case usage
}

struct Asset {
  let path: String
  let data: Data

  init(_ path: String, _ text: String) {
    self.path = path
    data = Data(text.utf8)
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

  func svg(_ attributes: String = "") -> String {
    let origin = "x=\"\(Int(frame.minX))\" y=\"\(Int(frame.minY))\""
    let dimensions = "width=\"\(Int(frame.width))\" height=\"\(Int(frame.height))\""
    let tail = attributes.isEmpty ? "" : " " + attributes
    return "<rect \(origin) \(dimensions) rx=\"\(radius)\"\(tail)/>"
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

// Project colors. The automatic gradient uses our sRGB approximation
// to the colorimetry in Finnish decree 827/1993, section 3.
let flatCard = "#FFFFFF"
let flatChip = "#D9B96B"
let chipEngraveColor = "#77602F"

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

// The contact engraving as (comment, path) features. Each path holds the
// mirrored commands for one feature, so left=right and top=bottom, and each
// is emitted with an <!-- --> comment so the SVG explains itself.
let engravingFeatures: [(label: String, path: String)] = [
  (
    "two full-width horizontal band lines (top, bottom)",
    "M \(chipLeft) \(bandTop) H \(chipRight) M \(chipLeft) \(bandBottom) H \(chipRight)"
  ),
  (
    "central contact ring: two half-arcs back to the start point",
    "M \(cx - ringRadius) \(cy) A \(ringRadius) \(ringRadius) 0 1 0 \(cx + ringRadius) \(cy) "
      + "A \(ringRadius) \(ringRadius) 0 1 0 \(cx - ringRadius) \(cy)"
  ),
  (
    "short verticals joining each card edge to the ring (top, bottom)",
    "M \(cx) \(chipTop) V \(bandTop) M \(cx) \(bandBottom) V \(chipBottom)"
  ),
  (
    "four corner dome arcs, band line to card edge, mirrored on both axes",
    "M \(cx - dome.outer) \(bandTop) Q \(cx - dome.control) \(chipTop) \(cx - dome.inner) \(chipTop) "
      + "M \(cx + dome.outer) \(bandTop) Q \(cx + dome.control) \(chipTop) \(cx + dome.inner) \(chipTop) "
      + "M \(cx - dome.outer) \(bandBottom) Q \(cx - dome.control) \(chipBottom) \(cx - dome.inner) \(chipBottom) "
      + "M \(cx + dome.outer) \(bandBottom) Q \(cx + dome.control) \(chipBottom) \(cx + dome.inner) \(chipBottom)"
  ),
  (
    "mid contact lines from each card edge to the ring (left, right)",
    "M \(chipLeft) \(cy) H \(cx - ringRadius) M \(cx + ringRadius) \(cy) H \(chipRight)"
  ),
]

let chipPad = chip.svg()
var chipBody = [
  "\t<defs>",
  "\t\t<clipPath id=\"pad\">",
  "\t\t\t\(chipPad)",
  "\t\t</clipPath>",
  "\t</defs>",
  "\t<!-- gold contact pad -->",
  "\t" + chip.svg("fill=\"\(flatChip)\""),
  "\t<g clip-path=\"url(#pad)\" fill=\"none\" stroke=\"\(chipEngraveColor)\" stroke-width=\"\(chipEngraveWidth)\">",
]
for feature in engravingFeatures {
  chipBody.append("\t\t<!-- \(feature.label) -->")
  chipBody.append("\t\t<path d=\"\(feature.path)\"/>")
}
chipBody.append("\t\t<!-- the pad edge, on top of the engraving -->")
chipBody.append("\t\t\(chipPad)")
chipBody.append("\t\t<!-- index dots, one centred in each band zone -->")
chipBody.append("\t\t" + circle(cx: cx, cy: cy + dotGap, radius: dotRadius, fill: chipEngraveColor))
chipBody.append("\t\t" + circle(cx: cx, cy: cy - dotGap, radius: dotRadius, fill: chipEngraveColor))
chipBody.append("\t</g>")

let iconJson = """
  {
    "fill" : {
      "automatic-gradient" : "extended-srgb:0.07451,0.26667,0.51373,1.00000"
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
  let cardLayer = layer(["\t<!-- the card body -->", "\t" + card.svg("fill=\"\(flatCard)\"")])
  return [
    Asset("\(bundle)/Assets/layer-card.svg", cardLayer),
    Asset("\(bundle)/Assets/layer-chip.svg", layer(chipBody)),
    Asset("\(bundle)/icon.json", iconJson),
  ]
}

do {
  var args = CommandLine.arguments.dropFirst().makeIterator()
  guard let path = args.next(), !path.isEmpty, !path.hasPrefix("-"), args.next() == nil
  else { throw ArtworkError.usage }
  try Asset.write(appArtwork(), in: URL(fileURLWithPath: path, isDirectory: true))
} catch ArtworkError.usage {
  FileHandle.standardError.write(Data("Usage: generate-icon.swift <repo-root>\n".utf8))
  exit(EXIT_FAILURE)
} catch {
  FileHandle.standardError.write(Data("Cannot generate the requested artwork.\n".utf8))
  exit(EXIT_FAILURE)
}

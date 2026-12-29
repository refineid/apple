// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CoreGraphics

  /// Fade light paper connected to the margins of the display bitmap.
  internal struct TravelPortraitPreview {
    private enum Limits {
      // A three-times display scale fits the 192-point portrait within this bound.
      static let maximumSide = 640
      static let white = 246
      static let fade = 24
      static let minimumPaper = 175
      static let maximumTint = 20
      static let marginDivisor = 20
      static let upperQuarter = 4
      static let tolerance = 12
      static let minimumRun = 4
      static let medianDivisor = 2
      static let edgeRange = 56
      static let shadowLimit = 155
      static let opaque = Int(UInt8.max)
      static let halfOpacity = 128
      static let alphaShift = 24
      static let redShift = 16
      static let greenShift = 8
    }

    private let width: Int
    private let pixels: UnsafeMutableBufferPointer<UInt32>
    private var height: Int { pixels.count / width }
    private var inset: Int { width / Limits.marginDivisor }
    private var margins: Range<Int> {
      (height / Limits.marginDivisor)..<(height / Limits.upperQuarter)
    }

    /// The bitmap context owns the preview storage.
    internal static func render(_ original: CGImage) -> CGImage {
      let scale = min(1, Double(Limits.maximumSide) / Double(max(original.width, original.height)))
      let columns = max(1, Int((Double(original.width) * scale).rounded()))
      let rows = max(1, Int((Double(original.height) * scale).rounded()))
      let layout =
        CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
      guard !Task.isCancelled,
        let context = CGContext(
          data: nil, width: columns, height: rows, bitsPerComponent: UInt8.bitWidth,
          bytesPerRow: columns * MemoryLayout<UInt32>.stride,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: layout),
        let storage = context.data
      else { return original }
      context.interpolationQuality = .high
      context.draw(original, in: CGRect(x: 0, y: 0, width: columns, height: rows))
      let buffer = UnsafeMutableBufferPointer(
        start: storage.bindMemory(to: UInt32.self, capacity: columns * rows), count: columns * rows)
      Self(width: columns, pixels: buffer).fadePaper()
      return context.makeImage() ?? original
    }

    private static func component(_ color: UInt32, shift: Int) -> Int {
      Int(UInt8(truncatingIfNeeded: color >> shift))
    }

    private func neutralLight(at index: Int) -> Int {
      let color = pixels[index]
      guard Self.component(color, shift: Limits.alphaShift) == Limits.opaque else { return 0 }
      let red = Self.component(color, shift: Limits.redShift)
      let green = Self.component(color, shift: Limits.greenShift)
      let blue = Self.component(color, shift: 0)
      let light = min(red, green, blue)
      return max(red, green, blue) - light <= Limits.maximumTint ? light : 0
    }

    /// A grey backdrop needs matching median tones in both upper margins.
    private func paperLevel() -> Int? {
      guard inset > 0, height >= Limits.marginDivisor else { return nil }
      func side(_ center: Int) -> Int {
        var samples = [Int]()
        for row in margins {
          for column in (center - inset)...(center + inset) {
            samples.append(neutralLight(at: row * width + column))
          }
        }
        samples.sort()
        return samples[samples.count / Limits.medianDivisor]
      }
      let left = side(inset)
      let right = side(width - 1 - inset)
      let light = min(left, right)
      guard light >= Limits.minimumPaper, abs(left - right) <= Limits.tolerance else { return nil }
      return min(light - Limits.tolerance, Limits.white)
    }

    /// A scanned border can separate the paper from the edge of the bitmap.
    private func marginSeed(column: Int, paper: Int) -> Int? {
      let required = max(Limits.minimumRun, margins.count / Limits.medianDivisor + 1)
      var run = 0
      for row in margins {
        let index = row * width + column
        run = neutralLight(at: index) >= paper ? run + 1 : 0
        if run == required { return index }
      }
      return nil
    }

    private func premultiplied(_ color: UInt32, alpha: Int) -> UInt32 {
      func channel(_ shift: Int) -> UInt32 {
        UInt32(Self.component(color, shift: shift) * alpha / Limits.opaque) << shift
      }
      return (UInt32(alpha) << Limits.alphaShift) | channel(Limits.redShift)
        | channel(Limits.greenShift) | channel(0)
    }

    // As on Android, avoid seeding the bottom center where a light shirt meets the crop.
    private func visitEdges(_ visit: (Int) -> Void) {
      for column in 0..<width { visit(column) }
      for row in 1..<height {
        visit(row * width)
        visit((row + 1) * width - 1)
      }
    }

    private func fadePaper() {
      let sampled = paperLevel()
      let paper = sampled ?? Limits.white
      let fade = sampled == nil ? Limits.fade : min(Limits.edgeRange, paper - Limits.shadowLimit)
      var queue = [Int]()
      func visit(_ index: Int) {
        let light = neutralLight(at: index)
        guard light > paper - fade else { return }
        let linear = max(0, paper - light) * Limits.opaque / fade
        let alpha = sampled == nil ? linear : linear * linear / Limits.opaque
        // Changing alpha marks this pixel as visited. Stop at darker contours.
        pixels[index] = premultiplied(pixels[index], alpha: alpha)
        if sampled == nil || alpha < Limits.halfOpacity { queue.append(index) }
      }
      visitEdges(visit)
      if queue.isEmpty, let sampled {
        for column in [inset, width - 1 - inset] {
          if let index = marginSeed(column: column, paper: sampled) { visit(index) }
        }
      }
      var next = 0
      while next < queue.count {
        if next.isMultiple(of: width), Task.isCancelled { return }
        let index = queue[next]
        next += 1
        if index >= width { visit(index - width) }
        if index + width < pixels.count { visit(index + width) }
        if !index.isMultiple(of: width) { visit(index - 1) }
        if !(index + 1).isMultiple(of: width) { visit(index + 1) }
      }
    }
  }
#endif

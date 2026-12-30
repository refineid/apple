// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CoreGraphics

  /// Swift counterpart of Core's emrtd/preview.rs.
  ///
  /// Only the bounded display bitmap is writable. The source remains
  /// available for copy and export.
  internal struct TravelPortraitPreview {
    private enum Limits {
      // A three-times display scale fits the 192-point portrait within this bound.
      static let maximumSide = 640
      static let minimumPaper = 175
      static let maximumTint = 20
      static let marginDivisor = 20
      static let upperQuarter = 4
      static let tolerance = 12
      static let minimumRun = 4
      static let halfDivisor = 2
      // Reach past a subsampled chroma block and cap gain in bright areas.
      static let edgeRadius = 2
      static let maximumGain = 4
      static let opaque = Int(UInt8.max)
      static let alphaShift = 24
      static let redShift = 16
      static let greenShift = 8
    }

    private enum Region {
      case interior, edge, fringe, paper
    }

    private struct Matte {
      var opacity: [UInt8]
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
      mask(buffer, width: columns)
      return context.makeImage() ?? original
    }

    /// The little-endian bitmap stores each word as 0xAARRGGBB.
    internal static func mask(_ pixels: UnsafeMutableBufferPointer<UInt32>, width: Int) {
      guard width > 0, !pixels.isEmpty, pixels.count.isMultiple(of: width),
        pixels.allSatisfy({ component($0, shift: Limits.alphaShift) == Limits.opaque })
      else { return }
      Self(width: width, pixels: pixels).fadePaper()
    }

    private static func component(_ color: UInt32, shift: Int) -> Int {
      Int(UInt8(truncatingIfNeeded: color >> shift))
    }

    private func tone(at index: Int) -> (darkest: Int, chroma: Int) {
      let color = pixels[index]
      let red = Self.component(color, shift: Limits.redShift)
      let green = Self.component(color, shift: Limits.greenShift)
      let blue = Self.component(color, shift: 0)
      let darkest = min(red, green, blue)
      return (darkest, max(red, green, blue) - darkest)
    }

    private func neutralLight(at index: Int) -> Int {
      let sample = tone(at: index)
      return sample.chroma <= Limits.maximumTint ? sample.darkest : 0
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
        return samples[samples.count / Limits.halfDivisor]
      }
      let left = side(inset)
      let right = side(width - 1 - inset)
      let light = min(left, right)
      guard light >= Limits.minimumPaper, abs(left - right) <= Limits.tolerance else { return nil }
      return light
    }

    /// A scanned border can separate the paper from the edge of the bitmap.
    private func marginSeed(column: Int, paper: Int) -> Int? {
      let required = max(Limits.minimumRun, margins.count / Limits.halfDivisor + 1)
      var run = 0
      for row in margins {
        let index = row * width + column
        run = neutralLight(at: index) >= paper ? run + 1 : 0
        if run == required { return index }
      }
      return nil
    }

    /// Include diagonal neighbours so a one-pixel strand stays attached.
    private func neighbors(of index: Int, radius: Int = 1, visit: (Int) -> Void) {
      let columnIndex = index % width
      let rowIndex = index / width
      let columns = max(0, columnIndex - radius)...min(width - 1, columnIndex + radius)
      for row in max(0, rowIndex - radius)...min(height - 1, rowIndex + radius) {
        for column in columns { visit(row * width + column) }
      }
    }

    /// Flood from the top and sides, leaving a light shirt at the bottom alone.
    private func regions(sampled: Int?) -> [Region] {
      let threshold = (sampled ?? Limits.opaque) - Limits.tolerance
      var map = [Region](repeating: .interior, count: pixels.count)
      var queue = [Int]()
      func seed(_ index: Int) {
        if map[index] == .interior, neutralLight(at: index) >= threshold {
          map[index] = .paper
          queue.append(index)
        }
      }
      for column in 0..<width { seed(column) }
      for row in 1..<height {
        seed(row * width)
        seed((row + 1) * width - 1)
      }
      if sampled != nil {
        for column in [inset, width - 1 - inset] {
          if let index = marginSeed(column: column, paper: threshold) { seed(index) }
        }
      }
      var next = 0
      while next < queue.count {
        neighbors(of: queue[next]) { index in
          guard map[index] == .interior else { return }
          if neutralLight(at: index) >= threshold {
            map[index] = .paper
            queue.append(index)
          } else {
            map[index] = .edge
          }
        }
        next += 1
      }
      expandFringe(&map, threshold: threshold, measured: sampled != nil)
      return map
    }

    private func expandFringe(_ map: inout [Region], threshold: Int, measured: Bool) {
      // Freeze the outer contour before looking for flecks behind it. A
      // pale gap must never become another seed inside the face.
      var queue = [Int]()
      let pale = threshold - threshold / Limits.maximumGain
      for index in map.indices where map[index] == .edge {
        if measured || tone(at: index).darkest >= pale { queue.append(index) }
      }
      let reach = measured ? max(1, inset / Limits.halfDivisor) : 1
      var next = 0
      for _ in 0..<reach {
        let end = queue.count
        while next < end {
          neighbors(of: queue[next]) { index in
            if map[index] == .interior {
              map[index] = .fringe
              queue.append(index)
            }
          }
          next += 1
        }
      }
    }

    private func coverage(at index: Int, region: Region, paper: Int) -> Int {
      if region == .paper { return 0 }
      if region == .interior { return Limits.opaque }
      let sample = tone(at: index)
      let fade = paper / Limits.maximumGain
      let pale = max(paper - fade, Limits.minimumPaper)
      let shade = max(0, sample.darkest - sample.chroma)
      let matte = min(fade, max(0, pale - shade)) * Limits.opaque / fade
      if region == .fringe {
        return sample.chroma <= Limits.maximumTint ? matte : Limits.opaque
      }
      // Estimate coverage from the strongest local contrast, preserving colour.
      var darkest = paper
      neighbors(of: index, radius: Limits.edgeRadius) { neighbor in
        darkest = min(darkest, tone(at: neighbor).darkest)
      }
      let contrast = max(paper - darkest, fade)
      let amount = max(0, paper - sample.darkest) * Limits.opaque / contrast
      return min(matte, max(amount, sample.chroma))
    }

    /// Discard isolated patches only when the centre is solid foreground.
    private func retainConnected(_ matte: inout Matte, center: Int) {
      var connected = [Bool](repeating: false, count: pixels.count)
      connected[center] = true
      var stack = [center]
      while let index = stack.popLast() {
        neighbors(of: index) { neighbor in
          if !connected[neighbor], matte.opacity[neighbor] != 0 {
            connected[neighbor] = true
            stack.append(neighbor)
          }
        }
      }
      for index in matte.opacity.indices where !connected[index] { matte.opacity[index] = 0 }
    }

    /// Subtract the scanned paper colour to recover premultiplied foreground.
    private func removePaper(_ paper: Int, from color: UInt32, alpha: Int) -> UInt32 {
      let spill = paper - paper * alpha / Limits.opaque
      func channel(_ shift: Int) -> UInt32 {
        let value = Self.component(color, shift: shift) - spill
        return UInt32(min(alpha, max(0, value))) << shift
      }
      return (UInt32(alpha) << Limits.alphaShift) | channel(Limits.redShift)
        | channel(Limits.greenShift) | channel(0)
    }

    private func fadePaper() {
      let sampled = paperLevel()
      let paper = sampled ?? Limits.opaque
      let map = regions(sampled: sampled)
      guard !Task.isCancelled else { return }
      var matte = Matte(
        opacity: map.indices.map { UInt8(coverage(at: $0, region: map[$0], paper: paper)) })
      let center = height / Limits.halfDivisor * width + width / Limits.halfDivisor
      if sampled != nil, map[center] == .interior {
        retainConnected(&matte, center: center)
      }
      guard !Task.isCancelled else { return }
      for index in pixels.indices where matte.opacity[index] != UInt8.max {
        pixels[index] = removePaper(paper, from: pixels[index], alpha: Int(matte.opacity[index]))
      }
    }
  }
#endif

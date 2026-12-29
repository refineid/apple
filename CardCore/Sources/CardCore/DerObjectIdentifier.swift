// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A canonical ASN.1 OBJECT IDENTIFIER (X.690 section 8.19).
///
/// Each encoded subidentifier must fit in UInt. This includes the combined
/// first two arcs. No component is truncated or skipped.
internal struct DerObjectIdentifier: Equatable, Hashable, Sendable {
  /// The three roots from X.660, annex A.
  private enum Root: UInt {
    case ituT = 0
    case iso = 1
    case jointIsoItuT = 2
  }

  private let root: Root
  private let second: UInt
  private var tail: [UInt]

  internal var dotted: String {
    ([root.rawValue, second] + tail).map(String.init).joined(separator: ".")
  }

  /// The contents octets without the universal tag and length.
  internal var content: Data {
    var output = Data()
    Self.append(root.rawValue * DerValues.oidFirstArcMultiplier + second, to: &output)
    for arc in tail { Self.append(arc, to: &output) }
    return output
  }

  /// Accept only canonical unsigned decimal components separated by dots.
  internal init?(dotted: String) {
    var components = dotted.split(separator: ".", omittingEmptySubsequences: false).makeIterator()
    guard let first = components.next().flatMap(Self.decimal),
      let parsedRoot = Root(rawValue: first),
      let branch = components.next().flatMap(Self.decimal)
    else { return nil }
    let multiplier = DerValues.oidFirstArcMultiplier
    guard parsedRoot == .jointIsoItuT || branch < multiplier,
      branch <= UInt.max - parsedRoot.rawValue * multiplier
    else { return nil }
    var descendants: [UInt] = []
    for component in components {
      guard let arc = Self.decimal(component) else { return nil }
      descendants.append(arc)
    }
    root = parsedRoot
    second = branch
    tail = descendants
  }

  /// Reserved for the project's static protocol registry.
  internal init(registered literal: StaticString) {
    guard let registered = Self(dotted: String(describing: literal)) else {
      preconditionFailure("Invalid registered object identifier")
    }
    self = registered
  }

  /// Read the first subidentifier in full before separating its two arcs.
  internal init?(content: Data) {
    var remaining = content
    guard let head = Self.read(from: &remaining) else { return nil }
    let multiplier = DerValues.oidFirstArcMultiplier
    let first = min(head / multiplier, Root.jointIsoItuT.rawValue)
    guard let parsedRoot = Root(rawValue: first) else { return nil }
    var descendants: [UInt] = []
    while !remaining.isEmpty {
      guard let arc = Self.read(from: &remaining) else { return nil }
      descendants.append(arc)
    }
    root = parsedRoot
    second = head - first * multiplier
    tail = descendants
  }

  /// Check X.690 section 8.19.2 without imposing an integer width on arcs.
  ///
  /// A canonical but unrepresentable protocol is unsupported. An empty,
  /// unterminated or padded identifier invalidates the security record.
  internal static func hasCanonicalArcs(_ content: Data) -> Bool {
    guard !content.isEmpty else { return false }
    var start = true
    for byte in content {
      if start, byte == DerValues.oidContinuationBit { return false }
      start = byte & DerValues.oidContinuationBit == 0
    }
    return start
  }

  private static func decimal(_ component: Substring) -> UInt? {
    guard !component.isEmpty, component.count == 1 || component.first != "0",
      component.utf8.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") })
    else { return nil }
    return UInt(component)
  }

  private static func read(from remaining: inout Data) -> UInt? {
    // X.690 section 8.19.2 forbids a leading zero septet with continuation.
    guard remaining.first != DerValues.oidContinuationBit else { return nil }
    var value: UInt = 0
    while let octet = remaining.popFirst() {
      guard value <= UInt.max >> DerValues.oidArcBits else { return nil }
      value = (value << DerValues.oidArcBits) | (UInt(octet) & DerValues.oidArcMask)
      if octet & DerValues.oidContinuationBit == 0 { return value }
    }
    return nil
  }

  private static func append(_ value: UInt, to output: inout Data) {
    var septets = [UInt8(value & DerValues.oidArcMask)]
    var remaining = value >> DerValues.oidArcBits
    while remaining > 0 {
      septets.append(DerValues.oidContinuationBit | UInt8(remaining & DerValues.oidArcMask))
      remaining >>= DerValues.oidArcBits
    }
    output.append(contentsOf: septets.reversed())
  }

  /// A registered child of this identifier.
  internal func appending(_ arcs: UInt...) -> Self {
    var child = self
    child.tail.append(contentsOf: arcs)
    return child
  }

  /// Compare whole arcs, including those spanning multiple octets.
  internal func suffix(after prefix: Self) -> ArraySlice<UInt>? {
    guard root == prefix.root, second == prefix.second, tail.starts(with: prefix.tail)
    else { return nil }
    return tail.dropFirst(prefix.tail.count)
  }
}

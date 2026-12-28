// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Optional payloads to read in addition to the MRZ, inventory and document checks.
public struct TravelDocumentSelection: OptionSet, Sendable {
  /// Portrait (DG2).
  public static let portrait = Self(rawValue: 1)
  /// Displayed signature (DG7), when listed.
  public static let signature = Self(rawValue: portrait.rawValue << 1)
  /// Additional personal and document details (DG11 and DG12), when listed.
  public static let additionalDetails = Self(rawValue: signature.rawValue << 1)
  /// The payloads requested by the identity view.
  public static let images: Self = [.portrait, .signature]
  /// All supported document payloads.
  public static let all: Self = [.images, .additionalDetails]

  /// Requested payload flags.
  public let rawValue: UInt8

  /// Combines payload flags.
  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  internal func files(in inventory: DataGroupInventory) -> [DataGroupNumber] {
    var files: [DataGroupNumber] = []
    if contains(.portrait) { files.append(.dg2) }
    if contains(.signature) { files.append(.dg7) }
    if contains(.additionalDetails) { files.append(contentsOf: [.dg11, .dg12]) }
    files.append(contentsOf: [.dg14, .dg15])
    return files.filter(inventory.contains)
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Which data groups a travel-document application carries, derived from
/// `EF.SOD` and sorted ascending by ``DataGroupNumber``.
///
/// Querying this inventory before reading optional data groups prevents
/// issuing `READ BINARY` against unprovisioned files, which can desynchronize
/// the card's secure-messaging send-sequence counter.
public struct DataGroupInventory: Equatable, Sendable {
  /// Sorted data-group numbers announced in `EF.SOD`.
  public let dataGroups: [DataGroupNumber]

  /// Whether the card carries the holder's handwritten signature (`EF.DG7`).
  public var carriesDisplayedSignature: Bool {
    dataGroups.contains(.dg7)
  }

  /// How many data groups the card announced.
  public var count: Int {
    dataGroups.count
  }

  /// Creates a sorted, deduplicated inventory from `dataGroups`.
  public init(dataGroups: [DataGroupNumber]) {
    self.dataGroups = Array(Set(dataGroups)).sorted()
  }

  /// Whether `group` is listed in the card's `EF.SOD` inventory.
  public func contains(_ group: DataGroupNumber) -> Bool {
    dataGroups.contains(group)
  }
}

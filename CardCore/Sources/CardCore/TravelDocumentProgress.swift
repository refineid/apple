// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Distinct encoded file bytes retained from one chip.
///
/// Completion describes
/// byte acquisition only. Hash and authentication checks can still fail.
public struct TravelDocumentProgress: Equatable, Sendable {
  private static let percentScale = 100

  /// Bytes accepted, including each file header once.
  public let accepted: Int
  /// Fixed sum of EF.SOD, DG1 and all other selected and listed files.
  public let total: Int
  /// Integer percentage rounded toward zero.
  public var percentage: Int { accepted * Self.percentScale / total }
}

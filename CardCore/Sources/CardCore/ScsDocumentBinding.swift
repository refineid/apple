// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Process-local identity of one uninterrupted SCS selection.
///
/// Never encoded into an SCS message. A reinserted card, a new publication
/// or a round trip through another selection retires the old identity.
public struct ScsDocumentBinding: Equatable, Sendable {
  private let selection: UUID
  private let source: UUID

  /// Uses the selection and source generations of the captured request.
  public init(selection: UUID, source: UUID) {
    self.selection = selection
    self.source = source
  }
}

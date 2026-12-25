// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A process-local identity for one paired reader.
public struct RemoteReaderID: Hashable, Sendable {
  private let token: UUID

  /// Issues a fresh identity without using a slot, name or card number.
  public init() {
    token = UUID()
  }
}

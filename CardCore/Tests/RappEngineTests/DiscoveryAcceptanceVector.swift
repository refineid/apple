// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The vendored routing corpus (RAPP v26.12.26 §2.2.1 and §4.3).

internal struct DiscoveryAcceptanceVector: Decodable {
  private enum CodingKeys: String, CodingKey {
    case expected = "expected"
    case name = "name"
    case publishedEpoch = "published_epoch"
    case publishedHintHex = "published_hint_hex"
    case requesterEpoch = "requester_epoch"
    case withdrawalInstanceName = "withdrawal_instance_name"
    case withdrawalCounter = "withdrawal_counter"
  }

  internal let name: String
  internal let publishedEpoch: UInt64
  internal let publishedHintHex: String
  internal let requesterEpoch: UInt64
  internal let withdrawalInstanceName: String?
  internal let withdrawalCounter: UInt64?
  internal let expected: String
}

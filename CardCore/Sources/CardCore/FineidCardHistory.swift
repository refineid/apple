// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// One complete COMPACT-TLV walk before a model can authorize an operation.
///
/// Unknown objects are skipped by length. A duplicated identity or service
/// object is ambiguous even if the first occurrence would be recognized.
internal struct FineidCardHistory {
  internal let identity: FineidPreIssuingData?
  internal let services: UInt8?

  internal init?(_ answer: AnswerToReset) {
    typealias Tag = FineidCardTypeValues.Tag
    guard answer.historicalBytes.first == FineidCardTypeValues.compactTlvCategoryIndicator
    else { return nil }
    var remaining = answer.historicalBytes.dropFirst()
    var parsedIdentity: FineidPreIssuingData?
    var parsedServices: UInt8?
    while let header = remaining.popFirst() {
      let length = Int(header & Tag.lengthMask)
      guard length <= remaining.count else { return nil }
      let payload = remaining.prefix(length)
      remaining = remaining.dropFirst(length)
      switch Tag(rawValue: header >> Tag.tagShift) {
      case .preIssuing:
        guard parsedIdentity == nil, let parsed = FineidPreIssuingData(fields: payload)
        else { return nil }
        parsedIdentity = parsed
      case .service:
        guard parsedServices == nil, payload.count == 1, let service = payload.first
        else { return nil }
        parsedServices = service
      case .country, .status, nil:
        continue
      }
    }
    self.identity = parsedIdentity
    self.services = parsedServices
  }
}

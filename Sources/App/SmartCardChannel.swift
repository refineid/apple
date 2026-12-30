// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation

/// App-side wait policy and trace wiring for ``SmartCardChannel``.
extension SmartCardChannel {
  /// How long one APDU may wait, set by the transport that owns the field.
  internal enum ResponseWait: Equatable, Sendable {
    case nearField
    case nearFieldRecovery
    case reader
  }

  /// Session wait budget for status and priming reads: short enough that a card
  /// busy signing for another client reports contention instead of stalling the UI.
  private static let sessionWaitSeconds = 4

  /// Maximum time allowed for an individual APDU response on near-field.
  internal static let nearFieldResponseSeconds = 10

  /// Maximum time allowed for an individual APDU response on near-field during recovery.
  ///
  /// Accommodates card anti-tamper penalty delays (FIA_AFL.1/PACE, typically 40-45+ seconds)
  /// within the ceiling of the system NFC slot session.
  internal static let nearFieldRecoveryResponseSeconds = 50

  /// Reader response budget accommodating progressive CAN-PACE delays and on-card crypto.
  internal static let readerResponseSeconds = 60

  internal init(
    nearField card: TKSmartCard,
    waits: ResponseWait,
    received: (@Sendable (Int, Duration) -> Void)?
  ) {
    var sink = Self.appTraceSink(inField: true)
    sink.received = received
    self.init(
      card,
      policy: Self.waitPolicy(for: waits),
      trace: sink
    )
  }

  internal init(_ smartCard: TKSmartCard) {
    let waits = Self.defaultWait(forSlotNamed: smartCard.slot.name)
    self.init(
      smartCard,
      policy: Self.waitPolicy(for: waits),
      trace: Self.appTraceSink(inField: false)
    )
  }

  /// Only an owned NFC hold guarantees a flush when the system sheet ends.
  private static func appTraceSink(inField: Bool) -> TraceSink {
    #if DEBUG
      TraceSink(
        exchange: { record in
          if inField {
            ExtensionTrace.record(record.line)
          } else {
            AppTrace.append(record.line)
          }
        },
        trace: nil,
        error: nil
      )
    #else
      .silent
    #endif
  }

  /// Determines the appropriate wait policy for a given smart card slot name.
  internal static func defaultWait(forSlotNamed name: String) -> ResponseWait {
    CardTransport.transport(forSlotNamed: name) == .nearField ? .nearField : .reader
  }

  private static func waitPolicy(for waits: ResponseWait) -> WaitPolicy {
    let sessionBudget = DispatchTimeInterval.seconds(Self.sessionWaitSeconds)
    switch waits {
    case .nearField:
      return WaitPolicy(
        sessionWait: sessionBudget,
        responseWait: .seconds(Self.nearFieldResponseSeconds),
        signatureRoute: .raw
      )
    case .nearFieldRecovery:
      return WaitPolicy(
        sessionWait: sessionBudget,
        responseWait: .seconds(Self.nearFieldRecoveryResponseSeconds),
        signatureRoute: .raw
      )
    case .reader:
      return WaitPolicy(
        sessionWait: sessionBudget,
        responseWait: .seconds(Self.readerResponseSeconds),
        signatureRoute: .raw
      )
    }
  }
}

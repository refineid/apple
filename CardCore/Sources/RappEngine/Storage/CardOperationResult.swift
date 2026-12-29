// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Typed output of one completed card operation.
internal enum CardOperationResult: Equatable {
  case certificate(Data)
  case identity(CardIdentity)
  /// The answer to reset, or its historical bytes; empty when the
  /// custodian's platform exposes neither.
  case inspection(answerToReset: Data)
  case signature(Data)
  /// The ordered signatures of a completed `batch_sign_documents`.
  case signatures([Data])
  case travel(TravelManifest)
}

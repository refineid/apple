// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The radio state names a trace needs, apart from Core Bluetooth.
public enum RappBleRadioState: Sendable, Equatable {
  case poweredOff
  case poweredOn
  case resetting
  case unauthorized
  case unknown
  case unsupported
}

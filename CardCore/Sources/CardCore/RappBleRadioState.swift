// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(CoreBluetooth)
  @preconcurrency import CoreBluetooth
#endif

/// The radio state names a trace needs, apart from Core Bluetooth.
public enum RappBleRadioState: Sendable, Equatable {
  case poweredOff
  case poweredOn
  case resetting
  case unauthorized
  case unknown
  case unsupported

  #if canImport(CoreBluetooth)
    /// The radio state name for a trace.
    internal init(_ state: CBManagerState) {
      self =
        switch state {
        case .poweredOff:
          .poweredOff

        case .poweredOn:
          .poweredOn

        case .resetting:
          .resetting

        case .unauthorized:
          .unauthorized

        case .unsupported:
          .unsupported

        default:
          .unknown
        }
    }
  #endif
}

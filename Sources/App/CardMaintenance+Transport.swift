// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation

extension CardMaintenance {
  internal enum Transport: String, CaseIterable, Sendable {
    case nearField = "nearField"
    case reader = "reader"

    internal var name: String {
      switch self {
      case .nearField:
        String(localized: "NFC")

      case .reader:
        String(localized: "Card reader")
      }
    }
  }

  internal static var availableTransports: [Transport] {
    #if REFINEID_LOCAL_CARD && os(iOS)
      if SupportedCardTransports.offersNearField {
        return [.reader, .nearField]
      }
    #endif
    return [.reader]
  }

  internal static var preferredTransport: Transport {
    guard let manager = TKSmartCardSlotManager.default else {
      return availableTransports.contains(.nearField) ? .nearField : .reader
    }
    let hasReader = manager.slotNames.contains { slotName in
      CardTransport.transport(forSlotNamed: slotName) == .reader
    }
    return hasReader || !availableTransports.contains(.nearField) ? .reader : .nearField
  }

  /// Bound when the management form opens, including both holds of a reset.
  @TaskLocal internal static var organizationSerial: ChipSerial?

  internal static var selectedOrganizationSerial: ChipSerial? {
    #if REFINEID_LOCAL_CARD && os(iOS)
      if case .organization(let prime) = PhoneCardPrime.current { return prime.chipSerial }
    #endif
    return nil
  }

  /// Check the card inside the authenticated channel before a mutation.
  ///
  /// PIN 2 and PUK operations expect to start at the main file.
  internal static func matchesOrganization(
    _ operations: CardOperations, expected: ChipSerial?
  ) -> Bool {
    guard let expected else { return true }
    guard let role = operations.channelPin else { return false }
    do {
      if role != .pin1 { try operations.selectCardApplication() }
      guard try operations.readChipSerial() == expected else { return false }
      if role != .pin1 { try operations.selectMainFile() }
      return true
    } catch {
      return false
    }
  }

  #if REFINEID_LOCAL_CARD && os(iOS)
    internal static func permitsHold(
      kind: ContactlessCardKind, operation: NearFieldOperation, expected: ChipSerial?
    ) -> Bool {
      if let expected {
        return kind == .organization && selectedOrganizationSerial == expected
      }
      return kind != .organization
        || ![.changePin1, .changePin2, .resetPin1, .resetPin2].contains(operation)
    }
  #endif
}

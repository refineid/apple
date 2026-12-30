// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import CryptoTokenKit
  import Foundation
  import os

  /// Asking `nfcd` for the slot.
  extension NearFieldCardSession {
    /// One system sheet spans the wait for contact and the card work.
    internal final class Presentation: @unchecked Sendable {
      private let session: TKSmartCardSlotNFCSession
      private let ended = OSAllocatedUnfairLock(initialState: false)
      internal let fieldID: UUID
      #if DEBUG
        internal let measurement = ExtensionTrace.NFCMeasurement()
        private let display = NearFieldReadout()
      #endif

      internal init(_ session: TKSmartCardSlotNFCSession, fieldID: UUID, opening: String) {
        self.session = session
        self.fieldID = fieldID
        #if DEBUG
          update(opening)
        #endif
      }

      internal func update(_ text: String) {
        #if DEBUG
          display.update(text, measurement: measurement) { [weak self] line in
            try? self?.session.update(message: line)
          }
        #else
          ended.withLock { flag in
            if !flag { try? session.update(message: text) }
          }
        #endif
      }

      internal func end() {
        let alreadyEnded = ended.withLock { flag in
          defer { flag = true }
          return flag
        }
        guard !alreadyEnded else { return }
        #if DEBUG
          display.stop()
          ExtensionTrace.record("nfc-app " + measurement.report)
        #endif
        session.end()
        PrimeStore.clearRegistrationField(matching: fieldID)
        #if DEBUG
          ExtensionTrace.flush()
        #endif
      }
    }

    /// Asks for the slot through the busy radio and the reader's pause
    /// after a field (``NearFieldSlotRequest``).
    internal static func openSlot(
      manager: TKSmartCardSlotManager,
      message: String
    ) async throws -> TKSmartCardSlotNFCSession {
      let answer = await NearFieldSlotRequest.request(
        attempt: { await createSlot(manager: manager, message: message) },
        pause: { interval in try? await Task.sleep(for: interval) }
      )
      switch answer {
      case .success(let opened):
        return opened

      case .failure(.busy):
        throw Failure.antennaBusy

      case .failure(.cancelled):
        throw Failure.dismissed

      case .failure(.readerPaused):
        throw Failure.readerCoolingDown

      case .failure(.refused):
        throw Failure.slotRefused
      }
    }

    /// One call into `createNFCSlot`, as a value.
    internal static func createSlot(
      manager: TKSmartCardSlotManager,
      message: String
    ) async -> Result<TKSmartCardSlotNFCSession, any Error> {
      await withCheckedContinuation { continuation in
        #if DEBUG
          let opening = NearFieldReadout.format(
            message, statistics: ExtensionTrace.NFCTotals().display(elapsed: .zero))
        #else
          let opening = message
        #endif
        manager.createNFCSlot(message: opening) { opened, error in
          guard let opened else {
            continuation.resume(returning: .failure(error ?? Failure.slotRefused))
            return
          }
          continuation.resume(returning: .success(opened))
        }
      }
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import Observation

  /// One local presentation for the uninterrupted antenna selection.
  @MainActor
  @Observable
  internal final class AntennaTravelCache {
    /// The card queue can observe dismissal without waiting on the main actor.
    internal struct Read: Sendable {
      internal let antenna: DocumentRegistry.Antenna
      internal let cancellation = WebEidCancellation()

      internal var isCurrent: Bool { antenna.isCurrent && !cancellation.isCancelled }
    }

    internal static let shared = AntennaTravelCache()

    @ObservationIgnored private var pending: Read?
    private var cached: (selection: DocumentRegistry.AntennaRegistration, data: TravelDocumentData)?

    internal func begin(
      lifetime: UUID, in travel: TravelDocumentModel
    ) -> Read? {
      guard !Task.isCancelled, lifetime == travel.lifetime,
        let antenna = DocumentRegistry.Antenna(in: travel.registry)
      else { return nil }
      pending?.cancellation.trip()
      let read = Read(antenna: antenna)
      pending = read
      return read
    }

    /// Drop any superseded document, including when a new registration
    /// succeeded but its optional image read did not.
    internal func end(_ read: Read?) {
      guard let read, pending?.cancellation === read.cancellation else { return }
      read.cancellation.trip()
      pending = nil
      if let cached, !cached.selection.isCurrent { self.cached = nil }
    }

    internal func document(
      for selection: DocumentRegistry.AntennaRegistration
    ) -> TravelDocumentData? {
      guard let cached, selection.registration == cached.selection.registration,
        selection.isCurrent, cached.selection.isCurrent
      else { return nil }
      return cached.data
    }

    internal func remember(
      _ document: TravelDocumentData, for selection: DocumentRegistry.AntennaRegistration
    ) {
      guard selection.registration.numbering == .citizen, selection.registration.generation != nil,
        selection.isCurrent, document.hasVerifiedImages
      else { return }
      cached = (selection, document)
    }

    /// Dropping focus to the system NFC sheet hides previously read data.
    ///
    /// Only leaving the foreground also cancels the setup worker.
    internal func resignActive(backgrounded: Bool) {
      if backgrounded {
        clear()
      } else {
        cached = nil
      }
    }

    internal func clear() {
      pending?.cancellation.trip()
      pending = nil
      cached = nil
    }
  }
#endif

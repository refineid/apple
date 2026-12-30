// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import Foundation
  import Observation
  import RappEngine

  /// Each opening grants one read with separate image requests available only on Mac.
  @MainActor
  @Observable
  internal final class RemoteTravelReads {
    internal private(set) var attempt: UUID? = UUID()
    internal private(set) var percentage: Int?
    internal private(set) var result: RemoteTravelResult?
    internal private(set) var failed = false
    private var started = false

    #if os(iOS)
      internal let fields = RappTravelRequest.Fields.all
    #else
      internal private(set) var item: TravelDocumentMedia.Item?
      internal var fields: RappTravelRequest.Fields { RemoteTravelResult.fields(for: item) }

      internal func request(_ image: TravelDocumentMedia.Item) {
        guard attempt == nil, result?.media.pending.contains(image) == true else { return }
        item = image
        failed = false
        attempt = UUID()
      }
    #endif

    /// A reappearing SwiftUI task must not resend a disclosure request.
    internal func claim(_ operation: UUID) -> Bool {
      guard attempt == operation, !started else { return false }
      started = true
      return true
    }

    internal func report(_ value: Int, for operation: UUID) {
      guard started, attempt == operation, value > (percentage ?? -1) else { return }
      percentage = value
    }

    internal func finish(_ operation: UUID, response: RemoteTravelResult?) {
      guard started, attempt == operation else { return }
      defer { cancel() }
      guard let response else {
        failed = true
        return
      }
      #if os(macOS)
        if let item {
          guard let merged = result?.adding(response, for: item) else {
            failed = true
            return
          }
          result = merged
          return
        }
      #endif
      result = response
    }

    internal func cancel() {
      attempt = nil
      started = false
      percentage = nil
      #if os(macOS)
        item = nil
      #endif
    }

    internal func clear() {
      cancel()
      result = nil
      failed = false
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  @MainActor
  internal protocol MacTravelProvider: AnyObject {
    var queue: CustodianCardQueue<UUID> { get }
    var disclosure: TravelDisclosure { get }
    var available: Bool { get }
    var attachment: ReaderAttachment? { get }
    func read(
      _ request: RappTravelRequest, via transfer: TravelTransfer, access: CardAccessNumber
    ) async throws -> RappTravelResult
    func peerNamed(_ name: RappDisplayName)
    func revoke(_ pairID: Data)
  }
#endif

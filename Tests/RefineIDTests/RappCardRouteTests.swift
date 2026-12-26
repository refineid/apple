// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct RappCardRouteTests {
  #if REFINEID_REMOTE_CARD || os(iOS)
    @Test
    internal func queuedOperationKeepsItsOriginalReaderAcrossSteps() async {
      let registry = DocumentRegistry()
      let card = DocumentRegistryTests.antenna("First")
      registry.replace([card])
      let queued = registry.sessionRoute
      #expect(queued.usesReader)
      #expect(queued.isCurrent(in: registry))
      await RappCardRoute.$current.withValue(queued) {
        registry.replace([DocumentRegistryTests.antenna(card.slotName)])
        let inherited = await Task { RappCardRoute.current }.value
        #expect(inherited == queued)
        #expect(!inherited.isCurrent(in: registry))
        #expect(registry.sessionRoute.isCurrent(in: registry))
        registry.replace([])
        #expect(!inherited.isCurrent(in: registry))
        #expect(inherited.usesReader)
      }
      #expect(RappCardRoute.current == .unavailable)
    }

  #endif

  @Test
  internal func readerAmbiguityRevokesTheChannelEvenWhenTheSameCardRemains() {
    let registry = DocumentRegistry()
    let card = DocumentRegistryTests.antenna("First")
    registry.replace([card])
    let held = registry.sessionRoute
    registry.replace([card, DocumentRegistryTests.antenna("Second")])
    #expect(!held.isCurrent(in: registry))
    #expect(registry.sessionRoute == .unavailable)
    registry.replace([card])
    #expect(!held.isCurrent(in: registry))
    #expect(registry.sessionRoute.usesReader)
  }

  @Test
  internal func coalescedSlotEventsRevokeEvenAnIdenticalInventory() {
    let registry = DocumentRegistry()
    let monitor = registry.routeMonitor
    let card = DocumentRegistryTests.antenna("First")
    registry.replace([card])
    let held = registry.sessionRoute
    monitor.interrupt()
    #expect(!monitor.permits(held))
    #expect(!held.isCurrent(in: registry))
    monitor.beginScan()
    registry.replace([card])
    #expect(!held.isCurrent(in: registry))
    #expect(registry.sessionRoute.isCurrent(in: registry))
    registry.replace([])
    let waiting = registry.sessionRoute
    monitor.topologyChanged(from: [], to: [CardTransport.nearFieldSlotMarker])
    #expect(monitor.permits(waiting))
    monitor.beginScan()
    monitor.topologyChanged(from: [], to: ["External"])
    registry.replace([])
    #expect(!registry.sessionRoute.isCurrent(in: registry))
    monitor.beginScan()
    registry.replace([])
    #expect(!monitor.permits(waiting))
    #expect(registry.sessionRoute.isCurrent(in: registry))
  }

  #if os(iOS) && REFINEID_LOCAL_CARD
    @Test
    internal func fullyRecordedBatchStillRequiresConfirmedCompletion() {
      let revoked = RappCardExecutor.BatchOutcome(signed: 2, outcome: .completionAmbiguous)
      let confirmed = RappCardExecutor.BatchOutcome(signed: 2, outcome: .result(Data()))
      #expect(!revoked.completed(expected: 2))
      #expect(!confirmed.completed(expected: 3))
      #expect(confirmed.completed(expected: 2))
    }

    @Test
    internal func expiredReaderCannotOpenAnAntennaSession() async {
      let isolated = DocumentRegistry()
      isolated.replace([DocumentRegistryTests.antenna("Unrelated")])
      let outcome = await RappCardRoute.$current.withValue(isolated.sessionRoute) {
        await RappCardExecutor.withCard(cardAccessNumber: nil, operation: .identity) { _ in
          Issue.record("An unrelated card was opened")
          return .result(Data())
        }
      }
      #expect(outcome == .refusedBeforeCredentialTransmit(.cardUnavailable))
    }
  #endif

  @Test
  internal func onlyContinuousClearInventoryPermitsTheAntenna() {
    let registry = DocumentRegistry()
    #expect(!registry.sessionRoute.isCurrent(in: registry))
    registry.replace([])
    let antenna = registry.sessionRoute
    #expect(!antenna.usesReader)
    registry.replace([DocumentRegistryTests.antenna(CardTransport.nearFieldSlotMarker)])
    #expect(antenna.isCurrent(in: registry))
    registry.replace([], inventory: .unavailable)
    #expect(!registry.sessionRoute.isCurrent(in: registry))
    registry.replace([])
    #expect(!antenna.isCurrent(in: registry))
    let next = registry.sessionRoute
    registry.replace([DocumentRegistryTests.antenna("External")])
    registry.replace([])
    #expect(!next.isCurrent(in: registry))
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct AntennaTravelCacheTests {
    @Test
    internal func identityReadSurvivesOnlyTheForegroundSheet() {
      let registry = DocumentRegistry()
      registry.replace([])
      let model = TravelDocumentModel(expectedCertificate: Data([1]), registry: registry)
      let lifetime = model.lifetime
      model.updateState(for: nil) { $0.read = .init(payload: .details) }
      model.resignIdentity(backgrounded: false)
      #expect(model.lifetime == lifetime)
      #expect(model.isReading)
      model.resignIdentity(backgrounded: true)
      #expect(model.lifetime != lifetime)
      #expect(!model.isReading)
    }

    @Test
    internal func systemSheetKeepsTheWorkerButBackgroundingRevokesIt() throws {
      let cache = AntennaTravelCache()
      let travel = TravelDocumentModel(expectedCertificate: nil, registry: DocumentRegistry())
      travel.registry.replace([])
      let pending = try #require(cache.begin(lifetime: travel.lifetime, in: travel))
      cache.resignActive(backgrounded: false)
      #expect(pending.isCurrent)
      cache.resignActive(backgrounded: true)
      #expect(!pending.isCurrent)
    }

    @Test
    internal func leavingSetupOrStartingANewReadRevokesTheWorker() throws {
      let cache = AntennaTravelCache()
      let travel = TravelDocumentModel(expectedCertificate: nil, registry: DocumentRegistry())
      travel.registry.replace([])
      let lifetime = travel.lifetime
      let first = try #require(cache.begin(lifetime: lifetime, in: travel))
      #expect(first.isCurrent)
      let next = try #require(cache.begin(lifetime: lifetime, in: travel))
      #expect(!first.isCurrent)
      #expect(next.isCurrent)
      cache.clear()
      travel.clearAll()
      #expect(!next.isCurrent)
      #expect(cache.begin(lifetime: lifetime, in: travel) == nil)
    }

    @Test
    internal func aReaderInterruptionCannotRebindThePendingPhoto() throws {
      let cache = AntennaTravelCache()
      let registry = DocumentRegistry()
      let travel = TravelDocumentModel(expectedCertificate: nil, registry: registry)
      registry.replace([])
      let pending = try #require(cache.begin(lifetime: travel.lifetime, in: travel))
      registry.routeMonitor.interrupt()
      registry.routeMonitor.beginScan()
      registry.replace([])
      #expect(!pending.isCurrent)
      #expect(cache.begin(lifetime: travel.lifetime, in: travel)?.isCurrent == true)
    }
  }
#endif

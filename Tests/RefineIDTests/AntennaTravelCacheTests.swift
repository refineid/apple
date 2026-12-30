// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct AntennaTravelCacheTests {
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

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct AntennaTravelCacheTests {
    @Test
    internal func unavailableAntennaExplainsTheActualFailure() {
      for reason in [
        NearFieldCardSession.Failure.antennaBusy, .readerCoolingDown, .slotRefused,
      ] {
        let error = TravelDocumentReader.ReadError.nearField(reason)
        #expect(error.errorDescription == CardPriming.summary(for: reason))
        let absent = TravelDocumentReader.ReadError.noCardPresent
        #expect(error.errorDescription != absent.errorDescription)
      }
    }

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
    internal func protectedPreviewSurvivesRelaunchOnlyForItsRegistration() throws {
      let directory = URL.temporaryDirectory.appending(
        path: UUID().uuidString, directoryHint: .isDirectory)
      let url = directory.appending(path: "preview")
      defer { try? FileManager.default.removeItem(at: directory) }
      let generation = UUID()
      let summary = TravelSummary.sample
      let preview = AntennaTravelCache.Preview(generation: generation, summary: summary)
      try AntennaTravelCache.save(preview, to: url)
      let resources = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
      #expect(resources.isExcludedFromBackup == true)
      let data = try Data(contentsOf: url)
      let decoded = try PropertyListDecoder().decode(AntennaTravelCache.Preview.self, from: data)
      #expect(decoded.summary(for: UUID()) == nil)
      let loaded = try #require(decoded.summary(for: generation))
      #expect(loaded.details.values[.personalNumber] == nil)
      #expect(loaded.details.values[.dateOfBirth] == nil)
      #expect(loaded.details.values[.documentNumber] == summary.details.values[.documentNumber])
      #expect(loaded.media.loaded == summary.media.loaded)
      #expect(loaded.media.loaded[.portrait] != nil)
      try AntennaTravelCache.removeOrphan(at: url, keeping: generation)
      #expect(try Data(contentsOf: url) == data)
      try AntennaTravelCache.removeOrphan(at: url, keeping: UUID())
      #expect(!FileManager.default.fileExists(atPath: url.path))
      try AntennaTravelCache.save(preview, to: url)
      try AntennaTravelCache.removeOrphan(at: url, keeping: nil)
      #expect(!FileManager.default.fileExists(atPath: url.path))
    }
  }
#endif

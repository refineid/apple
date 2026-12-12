// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

/// Rollback rejection tests for `TrustedListStore` (ETSI TS 119 612).
extension TrustedListStoreTests {
  private static let newerSequence: UInt64 = 5
  private static let olderSequence: UInt64 = 4
  private static let newerLotl = Data("lotl-seq-5".utf8)
  private static let olderLotl = Data("lotl-seq-4".utf8)
  private static let newerNational = Data("fi-seq-5".utf8)
  private static let olderNational = Data("fi-seq-4".utf8)
  private static let minuteSeconds: TimeInterval = 60
  nonisolated private static let syntheticCertificateByte: UInt8 = 7

  nonisolated internal static func list(
    _ kind: TrustedList.Kind,
    sequenceNumber: UInt64,
    issuedAt: Date,
    nextUpdate: Date?,
    pointers: [TrustedListPointer]
  ) -> TrustedList {
    func grantedService() -> TrustService {
      TrustService(
        provider: "Operator", name: "Service", kind: .qualifiedCertificates,
        certificates: [Data([Self.syntheticCertificateByte])], unreadableCertificates: 0,
        current: TrustService.StatusEntry(
          status: .granted, since: Date.distantPast, kind: .qualifiedCertificates),
        history: [])
    }
    let services: [TrustService] = kind == .euListOfTheLists ? [] : [grantedService()]
    return TrustedList(
      kind: kind, sequenceNumber: sequenceNumber, territory: Self.territory,
      operatorName: "Operator", issuedAt: issuedAt,
      nextUpdate: nextUpdate, pointers: pointers, services: services, signer: Data())
  }

  private static func rollbackReader() -> TrustedListSequenceReader {
    let pointer = TrustedListPointer(
      location: Self.nationalLocation, territory: Self.territory, kind: .euGeneric,
      format: .xml, signers: [], unreadableSigners: 0)
    return TrustedListSequenceReader(
      lotlByBytes: [
        Self.newerLotl: Self.list(
          .euListOfTheLists, sequenceNumber: Self.newerSequence, issuedAt: Self.fetchedAt,
          nextUpdate: Self.nextUpdate, pointers: [pointer]),
        Self.olderLotl: Self.list(
          .euListOfTheLists, sequenceNumber: Self.olderSequence, issuedAt: Self.fetchedAt,
          nextUpdate: Self.nextUpdate, pointers: [pointer]),
      ],
      nationalByBytes: [
        Self.newerNational: Self.list(
          .euGeneric, sequenceNumber: Self.newerSequence, issuedAt: Self.fetchedAt,
          nextUpdate: Self.nextUpdate, pointers: []),
        Self.olderNational: Self.list(
          .euGeneric, sequenceNumber: Self.olderSequence, issuedAt: Self.fetchedAt,
          nextUpdate: Self.nextUpdate, pointers: []),
      ]
    )
  }

  /// A fetched LOTL with a lower sequence number than the cached copy is
  /// rejected as a rollback, keeping the newer cache intact.
  @Test
  internal func rollbackOfListOfTheListsIsRejectedAndNewerCacheIsKept() async throws {
    let directory = try Self.directory()
    let reader = Self.rollbackReader()
    let initial = TrustedListStore(
      dependencies: Self.dependencies(
        network: TrustedListFakeNetwork(
          served: [
            TrustedLists.listOfTheListsLocation: Self.newerLotl,
            Self.nationalLocation: Self.newerNational,
          ],
          offline: false),
        reader: reader, directory: directory, now: Self.fetchedAt))
    await initial.refreshNow()
    #expect(initial.anchors?.fetchedAt == Self.fetchedAt)
    #expect(initial.lastRefreshFailure == nil)

    let later = Self.fetchedAt.addingTimeInterval(Self.minuteSeconds)
    let rollbackLotl = TrustedListStore(
      dependencies: Self.dependencies(
        network: TrustedListFakeNetwork(
          served: [
            TrustedLists.listOfTheListsLocation: Self.olderLotl,
            Self.nationalLocation: Self.newerNational,
          ],
          offline: false),
        reader: reader, directory: directory, now: later))
    await rollbackLotl.loadCache()
    await rollbackLotl.refreshNow()
    #expect(rollbackLotl.lastRefreshFailure == .unavailable)
    #expect(rollbackLotl.anchors?.fetchedAt == Self.fetchedAt)
  }

  /// A rolled-back national list is rejected while preserving the newer
  /// cached copy of that national list.
  @Test
  internal func rollbackOfNationalListKeepsNewerCachedNationalList() async throws {
    let directory = try Self.directory()
    let reader = Self.rollbackReader()
    let initial = TrustedListStore(
      dependencies: Self.dependencies(
        network: TrustedListFakeNetwork(
          served: [
            TrustedLists.listOfTheListsLocation: Self.newerLotl,
            Self.nationalLocation: Self.newerNational,
          ],
          offline: false),
        reader: reader, directory: directory, now: Self.fetchedAt))
    await initial.refreshNow()

    let later = Self.fetchedAt.addingTimeInterval(Self.minuteSeconds)
    let rollbackNational = TrustedListStore(
      dependencies: Self.dependencies(
        network: TrustedListFakeNetwork(
          served: [
            TrustedLists.listOfTheListsLocation: Self.newerLotl,
            Self.nationalLocation: Self.olderNational,
          ],
          offline: false),
        reader: reader, directory: directory, now: later))
    await rollbackNational.loadCache()
    await rollbackNational.refreshNow()
    #expect(rollbackNational.lastRefreshFailure == nil)
    let cachedAfter = try #require(TrustedListStore.cachedLists(rollbackNational.dependencies))
    let fiAfter = try #require(cachedAfter.national.first?.outcome)
    if case .success(let list) = fiAfter {
      #expect(list.sequenceNumber == Self.newerSequence)
    } else {
      Issue.record("Expected newer cached national list to be preserved")
    }
  }
}

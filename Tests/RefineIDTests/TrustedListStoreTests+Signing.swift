// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

extension TrustedListStoreTests {
  @Test
  internal func signingSharesTheRefreshStartedDuringDocumentReview() async throws {
    let directory = try Self.directory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let network = Self.served()
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let store = TrustedListStore(
      dependencies: .init(
        fetch: { location in
          if location == TrustedLists.listOfTheListsLocation {
            started.continuation.finish()
            var wait = release.stream.makeAsyncIterator()
            _ = await wait.next()
          }
          return try network.fetch(location)
        },
        directory: directory, reader: Self.reader(), now: { Self.fetchedAt }))
    async let review: Void = store.refreshIfNeeded()
    var wait = started.stream.makeAsyncIterator()
    _ = await wait.next()
    #expect(store.isRefreshing)
    let result = await store.signingAnchors {
      release.continuation.finish()
    }
    await review
    let signed = try result.get()
    #expect(signed.fetchedAt == Self.fetchedAt)
    #expect(network.fetches == [TrustedLists.listOfTheListsLocation, Self.nationalLocation])
    #expect(!store.isRefreshing)
  }
}

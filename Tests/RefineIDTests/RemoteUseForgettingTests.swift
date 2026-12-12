// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation
import RappRequester
import Testing

/// The holder's click turning remote use off, against a vault that keeps its
/// pairings in memory: the click is stored before anything is destroyed, its
/// pairings are destroyed, a later pairing stays, and nothing is cleared that
/// a failure or a later click should keep (STPA CC-100, CC-118).
@Suite(.serialized)
internal struct RemoteUseForgettingTests {
  /// A vault of records in memory, with the refusals a test asks for.
  internal final class FakeVault: PairingVault, @unchecked Sendable {
    internal var records: [Data: UInt64] = [:]
    internal var refusesListing = false
    internal var refusesDestroy: Set<Data> = []
    internal private(set) var destroyed: [Data] = []

    internal func activePairIDs() throws -> [Data] {
      if refusesListing { throw PairingVaultError.unavailable }
      return records.keys
        .sorted { first, second in first.lexicographicallyPrecedes(second) }
    }

    internal func createdAtMs(of pairID: Data) throws -> UInt64? {
      guard let created = records[pairID] else { throw PairingVaultError.notFound }
      return created
    }

    internal func destroy(_ pairID: Data) throws {
      if refusesDestroy.contains(pairID) { throw PairingVaultError.unavailable }
      guard records.removeValue(forKey: pairID) != nil else { throw PairingVaultError.notFound }
      destroyed.append(pairID)
    }

  }

  internal static let click: UInt64 = 1_000

  /// Pairings, as the vault names them.
  internal static let first = Data("first pairing".utf8)
  internal static let second = Data("second pairing".utf8)

  /// A store of its own, cleared before the test.
  internal static func store(_ name: String) -> RemoteUseForgetting.Store {
    UserDefaults.standard.removePersistentDomain(forName: name)
    return RemoteUseForgetting.Store(suiteName: name)
  }

  /// A vault holding `pairIDs`, made before the click.
  internal static func vault(_ pairIDs: Data...) -> FakeVault {
    let vault = FakeVault()
    for pairID in pairIDs {
      vault.records[pairID] = click - 1
    }
    return vault
  }

  @Test
  internal func aClickStoresItsPairingsBeforeForgetting() {
    let store = Self.store("fi.refineid.rapptests.forgetting.stored")
    let vault = Self.vault(Self.first, Self.second)

    RemoteUseForgetting.request(at: Self.click, listing: vault, in: store)

    let pending = RemoteUseForgetting.pending(in: store)
    #expect(pending?.clickedAtMs ?? 0 == Self.click)
    #expect(pending?.pairIDs == [Self.first, Self.second])
    #expect(pending?.needsListing == false)
    #expect(vault.records[Self.first] != nil)
  }

  @Test
  internal func finishingDestroysAndClears() {
    let store = Self.store("fi.refineid.rapptests.forgetting.finish")
    let vault = Self.vault(Self.first, Self.second)
    RemoteUseForgetting.request(at: Self.click, listing: vault, in: store)

    let outcome = RemoteUseForgetting.finish(in: vault, store: store)

    #expect(outcome.failures == 0)
    #expect(outcome.forgotten == [Self.first, Self.second])
    #expect(vault.records[Self.first] == nil)
    #expect(vault.records[Self.second] == nil)
    #expect(vault.destroyed == [Self.first, Self.second])
    #expect(RemoteUseForgetting.pending(in: store) == nil)
  }

  @Test
  internal func aPairingMadeAfterTheClickStays() {
    let store = Self.store("fi.refineid.rapptests.forgetting.later")
    let vault = Self.vault(Self.first)
    RemoteUseForgetting.request(at: Self.click, listing: vault, in: store)
    vault.records[Self.second] = Self.click + 1

    _ = RemoteUseForgetting.finish(in: vault, store: store)

    #expect(vault.records[Self.first] == nil)
    #expect(vault.records[Self.second] == Self.click + 1)
  }

  @Test
  internal func anUnlistedVaultIsListedOnTheNextAttempt() {
    let store = Self.store("fi.refineid.rapptests.forgetting.listing")
    let vault = Self.vault(Self.first)
    vault.refusesListing = true

    RemoteUseForgetting.request(at: Self.click, listing: vault, in: store)

    #expect(RemoteUseForgetting.pending(in: store)?.needsListing == true)

    vault.refusesListing = false
    let outcome = RemoteUseForgetting.finish(in: vault, store: store)

    #expect(outcome.forgotten == [Self.first])
    #expect(vault.records[Self.first] == nil)
    #expect(RemoteUseForgetting.pending(in: store) == nil)
  }

  @Test
  internal func aRefusedDestroyKeepsTheClickForTheNextAttempt() {
    let store = Self.store("fi.refineid.rapptests.forgetting.refused")
    let vault = Self.vault(Self.first)
    RemoteUseForgetting.request(at: Self.click, listing: vault, in: store)
    vault.refusesDestroy.insert(Self.first)

    let outcome = RemoteUseForgetting.finish(in: vault, store: store)

    #expect(outcome.failures == 1)
    #expect(RemoteUseForgetting.pending(in: store) != nil)

    vault.refusesDestroy.removeAll()
    let retried = RemoteUseForgetting.finish(in: vault, store: store)

    #expect(retried.forgotten == [Self.first])
    #expect(RemoteUseForgetting.pending(in: store) == nil)
  }

  @Test
  internal func aPairingTheVaultLostIsPassedOver() {
    let store = Self.store("fi.refineid.rapptests.forgetting.lost")
    let vault = Self.vault(Self.first, Self.second)
    RemoteUseForgetting.request(at: Self.click, listing: vault, in: store)
    vault.records[Self.second] = nil

    let outcome = RemoteUseForgetting.finish(in: vault, store: store)

    #expect(outcome.forgotten == [Self.first])
    #expect(outcome.failures == 0)
    #expect(RemoteUseForgetting.pending(in: store) == nil)
  }

  @Test
  internal func aSecondClickExtendsTheFirst() {
    let store = Self.store("fi.refineid.rapptests.forgetting.second")
    RemoteUseForgetting.request(at: Self.click, forgetting: [Self.first], listed: true, in: store)
    RemoteUseForgetting.request(
      at: Self.click + 5, forgetting: [Self.second], listed: true, in: store)

    let pending = RemoteUseForgetting.pending(in: store)
    #expect(pending?.clickedAtMs ?? 0 == Self.click + 5)
    #expect(pending?.pairIDs == [Self.first, Self.second])
  }

  @Test
  internal func anAttemptFinishesTheClickItRead() {
    let store = Self.store("fi.refineid.rapptests.forgetting.compare")
    let vault = Self.vault(Self.first)
    RemoteUseForgetting.request(at: Self.click, listing: vault, in: store)

    let outcome = RemoteUseForgetting.finish(in: vault, store: store)

    #expect(outcome.failures == 0)
    #expect(RemoteUseForgetting.pending(in: store) == nil)
    #expect(vault.records[Self.first] == nil)
  }
}

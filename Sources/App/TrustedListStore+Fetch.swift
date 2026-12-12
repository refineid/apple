// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import CardCore
import Foundation

/// Fetching the list of the lists and the national lists it points at.
extension TrustedListStore {
  /// How many national lists are fetched at once.
  nonisolated private static let concurrentFetches = 4

  /// Fetches and reads every list, stores the ones that read, and
  /// returns them; offline when the list of the lists could not be
  /// fetched for want of a connection, unavailable when it otherwise
  /// does not arrive or does not read, and unavailable when no
  /// national list reads: a husk must never pose as fresh lists.
  nonisolated internal static func fetchLists(
    _ dependencies: Dependencies
  ) async -> Result<TrustedLists, RefreshFailure> {
    let fetchedAt = dependencies.now()
    let reading: TrustedLists.Reading
    switch await Self.fetchAndReadLists(dependencies, fetchedAt: fetchedAt) {
    case .success(let read):
      reading = read

    case .failure(let failure):
      return .failure(failure)
    }
    let previousRecords = Self.cachedRecords(dependencies)
    let previousLists =
      previousRecords.isEmpty ? nil : (try? dependencies.reader.cached(previousRecords))
    guard !reading.lists.listOfTheLists.isStale(at: fetchedAt) else {
      Self.reportFetchFailure("list of the lists", TrustedListError.expired)
      return .failure(.unavailable)
    }
    if let previousLists,
      reading.lists.listOfTheLists.isRollback(of: previousLists.listOfTheLists)
    {
      Self.reportFetchFailure("list of the lists", TrustedListError.rollback)
      return .failure(.unavailable)
    }
    guard
      let settled = Self.settlingNationalLists(
        reading: reading,
        previousLists: previousLists,
        previousRecords: previousRecords,
        fetchedAt: fetchedAt,
        reader: dependencies.reader
      )
    else {
      return .failure(.unavailable)
    }
    Self.store(settled.cache, in: dependencies.directory)
    return .success(settled.lists)
  }

  /// Downloads and verifies the list of the lists (walking pivot LOTLs when
  /// the signer rotated) and its national lists.
  nonisolated private static func fetchAndReadLists(
    _ dependencies: Dependencies,
    fetchedAt: Date
  ) async -> Result<TrustedLists.Reading, RefreshFailure> {
    let bytes: Data
    do {
      bytes = try await dependencies.fetch(TrustedLists.listOfTheListsLocation)
    } catch {
      Self.reportFetchFailure("list of the lists", error)
      return .failure(SigningNetwork.isOffline(error) ? .offline : .unavailable)
    }
    let listOfTheLists: TrustedList
    let fetchedPivots: [String: Data]
    switch await Self.resolveListOfTheLists(bytes, dependencies: dependencies) {
    case .success(let resolved):
      listOfTheLists = resolved.list
      fetchedPivots = resolved.pivots

    case .failure(let failure):
      return .failure(failure)
    }
    let locations = listOfTheLists.pointers.filter(\.namesNationalList).compactMap(\.location)
    let national = await Self.fetchNational(locations, dependencies)
    let reading: TrustedLists.Reading
    do {
      reading = try await Task.detached(priority: .utility) {
        try dependencies.reader.lists(
          listOfTheLists: bytes,
          national: { location in fetchedPivots[location] ?? national[location] },
          fetchedAt: fetchedAt)
      }.value
    } catch {
      Self.reportFetchFailure("lists", error)
      return .failure(.unavailable)
    }
    for list in reading.lists.national {
      if case .failure(let failure) = list.outcome, failure != .notFetched {
        Self.reportFetchFailure(list.territory, failure)
      }
    }
    return .success(reading)
  }

  /// Verifies the LOTL directly, or fetches same-origin HTTPS `.xml` pivot
  /// LOTLs until an anchor verifies under the pinned signers.
  nonisolated private static func resolveListOfTheLists(
    _ bytes: Data,
    dependencies: Dependencies
  ) async -> Result<(list: TrustedList, pivots: [String: Data]), RefreshFailure> {
    do {
      return .success((try dependencies.reader.listOfTheLists(bytes), [:]))
    } catch TrustedListError.signerNotEntitled {
      // Signer may have rotated; fetch candidate pivot LOTLs below.
    } catch {
      Self.reportFetchFailure("list of the lists", error)
      return .failure(.unavailable)
    }
    let candidates = TrustedLists.candidatePivotLocations(in: bytes)
    guard !candidates.isEmpty else {
      Self.reportFetchFailure("list of the lists", TrustedListError.signerNotEntitled)
      return .failure(.unavailable)
    }
    var fetchedPivots: [String: Data] = [:]
    for location in candidates {
      if Task.isCancelled { return .failure(.unavailable) }
      guard let pivotBytes = try? await dependencies.fetch(location) else { continue }
      fetchedPivots[location] = pivotBytes
      if (try? dependencies.reader.listOfTheLists(pivotBytes)) != nil {
        break
      }
    }
    do {
      let resolved = try dependencies.reader.listOfTheLists(
        bytes, pivots: { location in fetchedPivots[location] })
      return .success((resolved, fetchedPivots))
    } catch {
      Self.reportFetchFailure("list of the lists", error)
      return .failure(.unavailable)
    }
  }

  /// Drops stale or rolled-back national lists, keeping the previously cached
  /// copy for any national list that was rejected or not fetched.
  nonisolated private static func settlingNationalLists(
    reading: TrustedLists.Reading,
    previousLists: TrustedLists?,
    previousRecords: [TrustedLists.CachedList],
    fetchedAt: Date,
    reader: any TrustedListReader
  ) -> TrustedLists.Reading? {
    var rejectedLocations: Set<String> = []
    for entry in reading.lists.national {
      guard let location = entry.location, case .success(let list) = entry.outcome else {
        continue
      }
      if list.isStale(at: fetchedAt) {
        Self.reportFetchFailure(entry.territory, TrustedListError.expired)
        rejectedLocations.insert(location)
        continue
      }
      if let previousList = Self.previousNationalList(at: location, in: previousLists),
        list.isRollback(of: previousList)
      {
        Self.reportFetchFailure(entry.territory, TrustedListError.rollback)
        rejectedLocations.insert(location)
      }
    }
    let keptRecords = Self.retainedNationalRecords(
      from: previousRecords,
      for: reading.lists.national,
      rejectedLocations: rejectedLocations
    )
    let finalReading: TrustedLists.Reading
    if rejectedLocations.isEmpty, keptRecords.isEmpty {
      finalReading = reading
    } else {
      var mergedRecords = reading.cache.filter { !rejectedLocations.contains($0.location) }
      mergedRecords.append(contentsOf: keptRecords)
      guard let rebuilt = try? reader.cached(mergedRecords) else {
        return nil
      }
      finalReading = TrustedLists.Reading(lists: rebuilt, cache: mergedRecords)
    }
    let nationalRead = finalReading.lists.national.contains { list in
      guard case .success = list.outcome else { return false }
      return true
    }
    return nationalRead ? finalReading : nil
  }

  nonisolated private static func previousNationalList(
    at location: String,
    in previousLists: TrustedLists?
  ) -> TrustedList? {
    guard
      let entry = previousLists?.national.first(where: { $0.location == location }),
      case .success(let list) = entry.outcome
    else {
      return nil
    }
    return list
  }

  nonisolated private static func retainedNationalRecords(
    from previousRecords: [TrustedLists.CachedList],
    for national: [TrustedLists.NationalList],
    rejectedLocations: Set<String>
  ) -> [TrustedLists.CachedList] {
    var retained: [TrustedLists.CachedList] = []
    for entry in national {
      guard let location = entry.location else { continue }
      let needsPrevious: Bool
      if case .failure = entry.outcome {
        needsPrevious = true
      } else {
        needsPrevious = rejectedLocations.contains(location)
      }
      if needsPrevious, let previous = previousRecords.first(where: { $0.location == location }) {
        retained.append(previous)
      }
    }
    return retained
  }

  /// The bytes of each location that arrives, a few at a time.
  ///
  /// Every worker is added before the group is drained, and each one
  /// walks its own slice in order, so every add happens before the first
  /// await on the group. A worker the caller cancels stops without
  /// recording its stop as a fetch failure.
  nonisolated private static func fetchNational(
    _ locations: [String],
    _ dependencies: Dependencies
  ) async -> [String: Data] {
    guard !locations.isEmpty else { return [:] }
    let workerCount = min(Self.concurrentFetches, locations.count)
    var slices = Array(repeating: [String](), count: workerCount)
    for (offset, location) in locations.enumerated() {
      slices[offset % workerCount].append(location)
    }
    return await withTaskGroup(of: [String: Data].self) { group in
      for slice in slices {
        group.addTask {
          var fetched: [String: Data] = [:]
          for location in slice {
            if Task.isCancelled { break }
            do {
              fetched[location] = try await dependencies.fetch(location)
            } catch {
              guard !Task.isCancelled else { break }
              Self.reportFetchFailure(location, error)
            }
          }
          return fetched
        }
      }
      var fetched: [String: Data] = [:]
      for await slice in group {
        fetched.merge(slice) { first, _ in first }
      }
      return fetched
    }
  }

  /// Reports one fetch or read failure in a development build: what
  /// was being fetched and the cause, never a certificate.
  nonisolated private static func reportFetchFailure(_ what: String, _ error: any Error) {
    #if DEBUG
      DevErrorLog.report("trusted list \(what): \(DevErrorLog.reason(error))", source: .app)
    #endif
  }
}

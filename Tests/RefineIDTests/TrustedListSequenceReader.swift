// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

@testable import CardCore
@testable import RefineIDTestHost

/// A test trusted-list reader mapping raw bytes to synthetic lists with
/// explicit sequence numbers.
internal struct TrustedListSequenceReader: TrustedListReader {
  internal let lotlByBytes: [Data: TrustedList]
  internal let nationalByBytes: [Data: TrustedList]

  internal func listOfTheLists(_ bytes: Data) throws -> TrustedList {
    guard let list = lotlByBytes[bytes] else { throw TrustedListError.signatureInvalid }
    return list
  }

  internal func lists(
    listOfTheLists bytes: Data,
    national: (String) -> Data?,
    fetchedAt: Date
  ) throws -> TrustedLists.Reading {
    let lotl = try listOfTheLists(bytes)
    var cache = [
      TrustedLists.CachedList(
        location: TrustedLists.listOfTheListsLocation, fetchedAt: fetchedAt,
        nextUpdate: lotl.nextUpdate, bytes: bytes)
    ]
    var entries: [TrustedLists.NationalList] = []
    for pointer in lotl.pointers where pointer.namesNationalList {
      if let location = pointer.location, let raw = national(location),
        let list = nationalByBytes[raw]
      {
        entries.append(
          TrustedLists.NationalList(
            territory: pointer.territory, location: location, outcome: .success(list)))
        cache.append(
          TrustedLists.CachedList(
            location: location, fetchedAt: fetchedAt, nextUpdate: list.nextUpdate, bytes: raw))
      } else {
        entries.append(
          TrustedLists.NationalList(
            territory: pointer.territory, location: pointer.location,
            outcome: .failure(.notFetched)))
      }
    }
    return TrustedLists.Reading(
      lists: TrustedLists(listOfTheLists: lotl, national: entries, fetchedAt: fetchedAt),
      cache: cache)
  }

  internal func cached(_ records: [TrustedLists.CachedList]) throws -> TrustedLists {
    guard let lotl = records.first(where: { $0.location == TrustedLists.listOfTheListsLocation })
    else {
      throw TrustedListError.notFetched
    }
    return try lists(
      listOfTheLists: lotl.bytes,
      national: { location in records.first { $0.location == location }?.bytes },
      fetchedAt: records.map(\.fetchedAt).min() ?? lotl.fetchedAt
    ).lists
  }
}

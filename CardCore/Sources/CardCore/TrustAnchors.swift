// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

/// The trust anchors a verdict is judged under, and when the lists they
/// came from were fetched (RFC 5280 section 6.1.1).
///
/// A certificate-issuing anchor ends the path of a document signer; a
/// time-stamping anchor ends the path of a time-stamp authority. A
/// certificate a document carries never becomes an anchor. The anchors
/// come from the EU trusted lists the shell fetches
/// (`init(trustedLists:)`); the software ships no anchor of its own.
public struct TrustAnchors: Sendable, Equatable {
  /// No anchor at all: nothing can be anchored.
  public static let empty = Self(anchors: [], fetchedAt: nil, listsValidUntil: nil)

  /// Every anchor.
  public let anchors: [TrustAnchor]

  /// When the shell fetched the lists the anchors came from; nil for
  /// anchors that come from no list.
  public let fetchedAt: Date?

  /// The earliest next update the lists the anchors came from
  /// announce.
  ///
  /// The anchors come from a stale list after it. Nil for anchors from
  /// no list, or from closed lists.
  public let listsValidUntil: Date?

  /// Exactly these anchors, fetched at `fetchedAt` from lists whose
  /// earliest next update is `listsValidUntil`.
  public init(anchors: [TrustAnchor], fetchedAt: Date?, listsValidUntil: Date?) {
    self.anchors = anchors
    self.fetchedAt = fetchedAt
    self.listsValidUntil = listsValidUntil
  }

  /// The anchors a relying party takes from `lists` at `now`.
  ///
  /// Omits anchors from any list past its `NextUpdate` at `now`. When the
  /// list of the lists itself is past its `NextUpdate` at `now`, no anchors
  /// are returned and `listsValidUntil` carries the expired next-update
  /// instant.
  public init(trustedLists lists: TrustedLists, at now: Date) {
    if lists.listOfTheLists.isStale(at: now) {
      self.init(
        anchors: [],
        fetchedAt: lists.fetchedAt,
        listsValidUntil: lists.listOfTheLists.nextUpdate
      )
      return
    }
    let freshNational = lists.national
      .compactMap { list in try? list.outcome.get() }
      .filter { list in !list.isStale(at: now) }
    var validUntil = lists.listOfTheLists.nextUpdate
    for list in freshNational {
      if let due = list.nextUpdate {
        validUntil = validUntil.map { current in min(current, due) } ?? due
      }
    }
    self.init(
      anchors: freshNational.flatMap { list in list.services.flatMap(\.anchors) },
      fetchedAt: lists.fetchedAt,
      listsValidUntil: validUntil
    )
  }

  /// The anchors a relying party takes from `lists` at `lists.fetchedAt`.
  ///
  /// Callers verifying against a live clock should prefer
  /// ``init(trustedLists:at:)``.
  public init(trustedLists lists: TrustedLists) {
    self.init(trustedLists: lists, at: lists.fetchedAt)
  }

  /// The certificates trusted for `role` at `instant`.
  public func certificates(for role: TrustAnchor.Role, at instant: Date) -> [Data] {
    anchors.filter { anchor in anchor.isTrusted(for: role, at: instant) }.map(\.certificate)
  }

  /// Whether a list the anchors come from is past its next update at
  /// `now` (TS 119 612 clause 5.3.15).
  public func isStale(at now: Date) -> Bool {
    listsValidUntil.map { until in until < now } ?? false
  }

  /// Returns these anchors when fresh at `now`, or an empty anchor set
  /// (preserving `fetchedAt` and `listsValidUntil`) when `isStale(at: now)`.
  public func effective(at now: Date) -> Self {
    isStale(at: now)
      ? Self(anchors: [], fetchedAt: fetchedAt, listsValidUntil: listsValidUntil)
      : self
  }
}

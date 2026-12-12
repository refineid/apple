// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

/// Bounded ETSI TS 119 612 LOTL pivot walking: advances LOTL signing
/// identities from the pinned Official Journal certificates across
/// same-origin HTTPS `.xml` pivot LOTLs with strictly increasing
/// `TSLSequenceNumber`s and cryptographic verification at every hop.
extension TrustedLists {
  /// One cryptographically verified pivot LOTL walked while advancing
  /// LOTL signers from the pinned Official Journal certificates.
  public struct VerifiedPivot: Sendable, Equatable {
    /// Where the pivot was fetched from.
    public let location: String

    /// The pivot's `NextUpdate` field, carried into cache metadata.
    public let nextUpdate: Date?

    /// The signed XML bytes of the pivot for offline re-verification.
    public let bytes: Data

    /// Groups one verified pivot record.
    public init(location: String, nextUpdate: Date?, bytes: Data) {
      self.location = location
      self.nextUpdate = nextUpdate
      self.bytes = bytes
    }
  }

  private struct PivotAnchor {
    let location: String
    let bytes: Data
    let pivot: TrustedList
    let pendingNewer: [(location: String, bytes: Data)]
  }

  private struct WalkedPivotChain {
    let signers: [Data]
    let sequenceNumber: UInt64
    let pivots: [VerifiedPivot]
  }

  /// Maximum number of candidate pivot LOTL URLs inspected in one walk.
  public static let maximumPivots = 32

  /// Required path suffix for pivot LOTL URLs.
  private static let pivotXmlSuffix = ".xml"

  /// Candidate pivot LOTL URLs listed in `SchemeInformationURI`.
  ///
  /// Only HTTPS `.xml` URLs on the exact same origin (host and port) as
  /// `lotlLocation` are accepted, bounded by ``maximumPivots`` and
  /// deduplicated in document order.
  public static func candidatePivotLocations(
    in bytes: Data,
    lotlLocation: String = Self.listOfTheListsLocation
  ) -> [String] {
    guard
      bytes.count <= TrustedList.maximumBytes,
      let lotlUrl = URL(string: lotlLocation),
      let lotlHost = lotlUrl.host?.lowercased(),
      let document = try? XmlDocument(bytes)
    else {
      return []
    }
    let root = document.root
    guard
      root.matches(TrustedListElement.namespace, TrustedListElement.trustServiceStatusList),
      let scheme = root.child(TrustedListElement.namespace, TrustedListElement.schemeInformation),
      let uriContainer = scheme.child(
        TrustedListElement.namespace, TrustedListElement.schemeInformationUri)
    else {
      return []
    }
    let entries = uriContainer.children(TrustedListElement.namespace, TrustedListElement.uri)
    var pivots: [String] = []
    for entry in entries {
      if pivots.count >= Self.maximumPivots { break }
      let text = XadesXmlParser.trimmed(entry.text)
      guard
        Self.isValidPivotLocation(
          text,
          lotlLocation: lotlLocation,
          lotlHost: lotlHost,
          lotlPort: lotlUrl.port),
        !pivots.contains(text)
      else {
        continue
      }
      pivots.append(text)
    }
    return pivots
  }

  /// Verifies a LOTL directly under `signers`, or walks the ETSI TS 119 612
  /// pivot LOTL chain forward from `signers` when the LOTL signer has rotated.
  ///
  /// Every pivot in the chain must verify cryptographically under the
  /// previous step's self-pointer signers and carry a strictly increasing
  /// `TSLSequenceNumber`. Historical pivots are not checked for `NextUpdate`,
  /// because archived pivots are expected to be past their original schedule.
  public static func readListOfTheListsWithPivots(
    _ bytes: Data,
    signers: [Data],
    lotlLocation: String = Self.listOfTheListsLocation,
    fetch: (String) -> Data?
  ) throws -> (list: TrustedList, pivots: [VerifiedPivot]) {
    do {
      let list = try TrustedList.read(bytes, signers: signers)
      guard list.kind == .euListOfTheLists else {
        throw TrustedListError.notListOfTheLists
      }
      return (list, [])
    } catch TrustedListError.signerNotEntitled {
      // Fall through to bounded pivot walking below.
    }
    return try Self.walkPivots(
      lotlBytes: bytes,
      pinnedSigners: signers,
      lotlLocation: lotlLocation,
      fetch: fetch
    )
  }

  /// Whether `text` is an HTTPS `.xml` URL on the exact same origin as
  /// `lotlLocation` and distinct from it.
  private static func isValidPivotLocation(
    _ text: String,
    lotlLocation: String,
    lotlHost: String,
    lotlPort: Int?
  ) -> Bool {
    guard
      text != lotlLocation,
      let url = URL(string: text),
      url.scheme?.lowercased() == "https",
      url.host?.lowercased() == lotlHost,
      url.port == lotlPort,
      url.path.hasSuffix(Self.pivotXmlSuffix)
    else {
      return false
    }
    return true
  }

  /// Walks candidate pivots newest-to-oldest to find an anchor verified
  /// under `pinnedSigners`, then verifies stacked newer pivots forward and
  /// finally verifies `lotlBytes`.
  private static func walkPivots(
    lotlBytes: Data,
    pinnedSigners: [Data],
    lotlLocation: String,
    fetch: (String) -> Data?
  ) throws -> (list: TrustedList, pivots: [VerifiedPivot]) {
    let candidates = Self.candidatePivotLocations(in: lotlBytes, lotlLocation: lotlLocation)
    guard !candidates.isEmpty else {
      throw TrustedListError.signerNotEntitled
    }
    guard
      let anchored = Self.findPivotAnchor(
        candidates: candidates,
        pinnedSigners: pinnedSigners,
        fetch: fetch)
    else {
      throw TrustedListError.signerNotEntitled
    }
    let initialSigners = anchored.pivot.selfPointerSigners
    guard !initialSigners.isEmpty else {
      throw TrustedListError.signerNotEntitled
    }
    let walked = Self.advancePivotChain(
      pendingNewer: anchored.pendingNewer,
      startingSigners: initialSigners,
      startingSequence: anchored.pivot.sequenceNumber,
      initialPivot: VerifiedPivot(
        location: anchored.location,
        nextUpdate: anchored.pivot.nextUpdate,
        bytes: anchored.bytes)
    )
    let list = try TrustedList.read(lotlBytes, signers: walked.signers)
    guard list.kind == .euListOfTheLists else {
      throw TrustedListError.notListOfTheLists
    }
    guard list.sequenceNumber > walked.sequenceNumber else {
      throw TrustedListError.rollback
    }
    return (list, walked.pivots)
  }

  /// Finds the newest pivot in `candidates` that verifies directly under
  /// `pinnedSigners`, returning it alongside any newer pivots fetched on the
  /// way there.
  private static func findPivotAnchor(
    candidates: [String],
    pinnedSigners: [Data],
    fetch: (String) -> Data?
  ) -> PivotAnchor? {
    var pendingNewer: [(location: String, bytes: Data)] = []
    for location in candidates {
      guard let pivotBytes = fetch(location) else { continue }
      do {
        let pivot = try TrustedList.read(pivotBytes, signers: pinnedSigners)
        if pivot.kind == .euListOfTheLists {
          return PivotAnchor(
            location: location,
            bytes: pivotBytes,
            pivot: pivot,
            pendingNewer: pendingNewer)
        }
      } catch TrustedListError.signerNotEntitled {
        pendingNewer.append((location, pivotBytes))
      } catch {
        continue
      }
    }
    return nil
  }

  /// Verifies stacked newer pivots from oldest to newest, enforcing strictly
  /// increasing `TSLSequenceNumber` and advancing `selfPointerSigners`.
  private static func advancePivotChain(
    pendingNewer: [(location: String, bytes: Data)],
    startingSigners: [Data],
    startingSequence: UInt64,
    initialPivot: VerifiedPivot
  ) -> WalkedPivotChain {
    var currentSigners = startingSigners
    var previousSequence = startingSequence
    var usedPivots = [initialPivot]
    for candidate in pendingNewer.reversed() {
      guard
        let pivot = try? TrustedList.read(candidate.bytes, signers: currentSigners),
        pivot.kind == .euListOfTheLists,
        pivot.sequenceNumber > previousSequence
      else {
        continue
      }
      let nextSigners = pivot.selfPointerSigners
      guard !nextSigners.isEmpty else { continue }
      currentSigners = nextSigners
      previousSequence = pivot.sequenceNumber
      usedPivots.append(
        VerifiedPivot(
          location: candidate.location,
          nextUpdate: pivot.nextUpdate,
          bytes: candidate.bytes))
    }
    return WalkedPivotChain(
      signers: currentSigners,
      sequenceNumber: previousSequence,
      pivots: usedPivots)
  }
}

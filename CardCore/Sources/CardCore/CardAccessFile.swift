// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// EF.CardAccess observations from a single read (ICAO Doc 9303 Part 11
/// sections 9.1 and 9.2).
///
/// Diagnostics can present the entries that parsed. The handshake requires
/// a complete file and uses only the suites admitted by CardAccess.
public struct CardAccessFile: Sendable {
  private enum ProtocolInfo: Equatable, Sendable {
    case other(DerObjectIdentifier)
    case pace(CardAccessValues.Mechanism)
  }

  /// One protocol reported by the card.
  public struct SecurityInfo: Equatable, Sendable {
    private let identifier: ProtocolInfo

    /// Only PACEInfo has the version and optional domain parameter below.
    public let version: Int?

    /// Standardized or card-specific parameter identifier, when present.
    public let parameterID: Int?

    /// Complete dotted protocol identifier as reported by the card.
    public var objectIdentifier: String {
      switch identifier {
      case .other(let oid):
        oid.dotted

      case .pace(let mechanism):
        mechanism.identifier.dotted
      }
    }

    /// Registered PACE name, if the protocol is known.
    public var protocolName: String? { mechanism?.name }

    /// Published group name for a standardized domain parameter.
    public var parameterName: String? { parameter?.name }

    /// Whether this is a registered PACE mechanism.
    public var isPace: Bool { mechanism != nil }

    /// Whether the advertised mechanism specifies integrated mapping.
    public var usesIntegratedMapping: Bool { mechanism?.mapping.isIntegrated == true }

    /// The published identifier remains visible even for an unknown parameter.
    public var summary: String {
      guard let protocolName, let version else { return objectIdentifier }
      var text = protocolName + " v\(version)"
      if let parameterID {
        text += " param=\(parameterID)"
        if let parameterName { text += " (\(parameterName))" }
      }
      return text + " [\(objectIdentifier)]"
    }

    internal var suite: PaceInfo? {
      guard let mapping = mechanism?.supportedMapping, version == Int(PaceValues.paceInfoVersion),
        let parameter, let domain = PaceDomain(parameter: parameter)
      else { return nil }
      return PaceInfo(mapping: mapping, domain: domain)
    }

    private var mechanism: CardAccessValues.Mechanism? {
      guard case .pace(let value) = identifier else { return nil }
      return value
    }

    private var parameter: StandardizedDomainParameter? {
      guard let parameterID, let octet = UInt8(exactly: parameterID) else { return nil }
      return StandardizedDomainParameter(rawValue: octet)
    }

    /// A protocol must be the first field.
    ///
    /// Interpret the remaining fields
    /// only when the identifier selects the PACEInfo grammar.
    fileprivate init?(_ entry: DerTlvRecord) throws(CardAccess.Failure) {
      guard entry.tag == DerValues.tagSequence,
        let fields = try? DerTlvRecord.canonicalSequence(in: entry.value),
        let first = fields.first, first.tag == DerValues.tagObjectIdentifier
      else { throw .malformedSecurityInfo }
      guard let oid = try Self.parsedProtocol(first.value) else { return nil }

      guard let advertised = CardAccessValues.Mechanism(oid) else {
        identifier = .other(oid)
        version = nil
        parameterID = nil
        return
      }
      var values = fields.dropFirst()
      guard let versionField = values.popFirst(), let reportedVersion = Self.integer(versionField)
      else {
        if advertised.supportedMapping != nil { throw .malformedPaceInfo }
        return nil
      }
      if let optional = values.popFirst() {
        guard values.isEmpty, let parameterField = Self.integer(optional) else {
          if advertised.supportedMapping != nil { throw .malformedPaceInfo }
          return nil
        }
        guard let value = parameterField.nonnegative else { return nil }
        parameterID = value
      } else {
        parameterID = nil
      }
      guard let number = reportedVersion.nonnegative else { return nil }
      identifier = .pace(advertised)
      version = number
    }

    private static func parsedProtocol(_ contents: Data) throws(CardAccess.Failure)
      -> DerObjectIdentifier?
    {
      if let oid = DerObjectIdentifier(content: contents) { return oid }
      guard DerObjectIdentifier.hasCanonicalArcs(contents) else { throw .malformedSecurityInfo }
      return nil
    }

    private static func integer(_ record: DerTlvRecord) -> SecurityInfoInteger? {
      guard record.tag == DerValues.tagInteger else { return nil }
      return SecurityInfoInteger(content: record.value)
    }
  }

  /// All representable entries, in the order the card supplied them.
  public let entries: [SecurityInfo]

  /// Even when a useful entry follows a malformed entry, it cannot authorize a session.
  internal let failure: CardAccess.Failure?

  /// Observe a single EF.CardAccess file, retaining any parse failure.
  ///
  /// Accept the card's presentation order even when the elements of the
  /// SET are unsorted. Selection is by domain preference, independent
  /// of that order. This reader does not certify canonical DER.
  public init(der: Data) {
    guard let records = try? DerTlvRecord.canonicalSequence(in: der),
      records.count == 1, let set = records.first, set.tag == DerValues.tagSet,
      let children = try? DerTlvRecord.framedSequence(in: set.value)
    else {
      entries = []
      failure = .notSecurityInfos
      return
    }

    var parsed: [SecurityInfo] = []
    var firstFailure: CardAccess.Failure?
    for entry in children {
      guard entry.hasMinimalLength else {
        firstFailure = firstFailure ?? .malformedSecurityInfo
        continue
      }
      do {
        if let info = try SecurityInfo(entry.record) { parsed.append(info) }
      } catch {
        firstFailure = firstFailure ?? error
      }
    }
    entries = parsed
    failure = firstFailure
  }
}

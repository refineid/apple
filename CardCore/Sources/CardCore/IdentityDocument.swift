// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// One catalog entry, projected through exactly one effective source.
///
/// The registry controls the lifetime of the ID. It must retire a selection
/// when its insertion ends, even if a replacement has the same display text.
public struct IdentityDocument: Equatable, Sendable {
  /// Identity of this entry for the lifetime of its catalog membership.
  public let documentID: DocumentID

  /// Printed number for display only.
  public let printedNumber: PrintedSerial?

  /// Display name supplied by the effective reader.
  public let holderLine: String?

  /// Local readers reporting this document.
  public let localSources: Set<LocalReaderID>

  /// Paired readers reporting this document.
  public let remoteSources: Set<RemoteReaderID>

  /// The only source supplying certificates, setup state and readiness.
  public let source: DocumentSource

  /// Document profile observed through the effective source.
  public var kind: DocumentKind { source.kind }

  /// Operations supported by this document profile.
  public var capabilities: DocumentCapabilities { kind.capabilities }

  /// Setup step on the effective source.
  public var lifecycle: DocumentLifecycle { source.lifecycle }

  /// Certificate inventory on the effective source.
  public var certificates: DocumentCertificates? { source.certificates }

  /// Eligibility decisions for the effective source.
  public var readiness: DocumentReadiness { source.readiness }

  /// Preferred label, leaving an unnamed document's fallback to the view.
  public var displayTitle: String? { printedNumber?.value ?? holderLine }

  /// Combines only reports with the same profile and exact authentication leaf.
  ///
  /// A source without a verified match stands alone. The registry withdraws
  /// remote reports across the catalog as soon as any local card appears.
  public init?(
    documentID: DocumentID,
    source: DocumentSource,
    otherSources: [DocumentSource],
    printedNumber: PrintedSerial?,
    holderLine: String?
  ) {
    var local = Set<LocalReaderID>()
    var remote = Set<RemoteReaderID>()
    for report in otherSources {
      guard report.kind == source.kind,
        let leaf = source.certificates?.auth?.leafDER,
        report.certificates?.auth?.leafDER == leaf
      else { return nil }
    }
    for report in [source] + otherSources {
      switch report.reader {
      case .local(let reader):
        guard local.insert(reader).inserted else { return nil }

      case .remote(let reader):
        guard remote.insert(reader).inserted else { return nil }
      }
    }
    guard local.isEmpty || remote.isEmpty else { return nil }
    self.documentID = documentID
    self.source = source
    self.printedNumber = printedNumber
    self.holderLine = holderLine
    localSources = local
    remoteSources = remote
  }
}

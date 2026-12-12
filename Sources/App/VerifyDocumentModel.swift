// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import CardCore
import Foundation
import SwiftUI

/// Verifies one chosen signed document and holds its report.
///
/// The verdict is computed offline from the evidence the document
/// carries. A path certificate whose revocation the document left
/// unavailable is then asked of the network, and that answer is judged
/// at the time of the check. Each verification carries a generation;
/// a result or answer from an earlier one is dropped.
@MainActor
internal final class VerifyDocumentModel: ObservableObject {
  /// One signature found in the document, with whether its live
  /// revocation check is still running.
  internal struct SignatureRow: Sendable {
    internal let rowIndex: Int
    internal let generation: Int
    internal var entry: DocumentVerification.SignatureEntry
    internal var checking: Bool
  }

  internal enum Phase {
    case idle
    case verifying
    case needsDetachedContent
    case report([SignatureRow], documentTimestamps: [TimestampState])
    case failed(String)
  }

  /// How a document becomes a report and a query a live answer.
  internal struct Dependencies: Sendable {
    /// The app's verifier, under the anchors the trusted lists yield
    /// and the clock.
    internal static let live = Self(
      anchors: { await TrustedListStore.shared.verificationAnchors() },
      verify: { document, anchors in
        try DocumentVerification.verify(document: document, anchors: anchors)
      },
      verifyDetached: { signature, content, anchors in
        try DocumentVerification.verify(
          detachedSignature: signature, content: content, anchors: anchors)
      },
      liveStatus: VerifyDocumentModel.liveStatus(of:),
      now: Date.init
    )

    /// The anchors to verify under, or why no trusted list could be read.
    internal let anchors:
      @Sendable () async -> Result<TrustAnchors, TrustedListStore.RefreshFailure>

    /// Verifies one document offline under the anchors.
    internal let verify:
      @Sendable (Data, TrustAnchors) throws -> DocumentVerification.DocumentReport

    /// Verifies one detached CAdES signature against its signed content offline.
    internal let verifyDetached:
      @Sendable (Data, Data, TrustAnchors) throws -> DocumentVerification.DocumentReport

    /// The live evidence for one path certificate, nil when none came.
    internal let liveStatus:
      @Sendable (DocumentVerification.RevocationQuery) async ->
        ValidationMaterialCollector.StatusEvidence?

    /// The time a live answer is judged at.
    internal let now: @Sendable () -> Date

    internal init(
      anchors:
        @escaping @Sendable () async -> Result<TrustAnchors, TrustedListStore.RefreshFailure>,
      verify:
        @escaping @Sendable (Data, TrustAnchors) throws -> DocumentVerification.DocumentReport,
      verifyDetached:
        @escaping @Sendable (Data, Data, TrustAnchors) throws -> DocumentVerification.DocumentReport,
      liveStatus:
        @escaping @Sendable (DocumentVerification.RevocationQuery) async ->
        ValidationMaterialCollector.StatusEvidence?,
      now: @escaping @Sendable () -> Date
    ) {
      self.anchors = anchors
      self.verify = verify
      self.verifyDetached = verifyDetached
      self.liveStatus = liveStatus
      self.now = now
    }

    internal init(
      anchors:
        @escaping @Sendable () async -> Result<TrustAnchors, TrustedListStore.RefreshFailure>,
      verify:
        @escaping @Sendable (Data, TrustAnchors) throws -> DocumentVerification.DocumentReport,
      liveStatus:
        @escaping @Sendable (DocumentVerification.RevocationQuery) async ->
        ValidationMaterialCollector.StatusEvidence?,
      now: @escaping @Sendable () -> Date
    ) {
      self.init(
        anchors: anchors,
        verify: verify,
        verifyDetached: { signature, content, trustAnchors in
          try DocumentVerification.verify(
            detachedSignature: signature, content: content, anchors: trustAnchors)
        },
        liveStatus: liveStatus,
        now: now
      )
    }
  }

  /// The message when no trusted list is stored and the device is
  /// offline, so none can be fetched.
  internal static var offlineWithoutTrustedListsMessage: String {
    text(
      "verify.errorOfflineNoTrustedLists",
      """
      No EU trusted lists are stored yet and this device is offline. \
      Connect to the internet once to fetch them; after that, documents verify offline too.
      """
    )
  }

  /// The message for a detached CAdES signature whose signed content file
  /// has not been chosen yet.
  internal static var detachedContentRequiredMessage: String {
    text(
      "verify.detachedContentRequired",
      "This is a detached signature (.p7s). Choose the signed file to verify it.")
  }

  /// The message for a document without signatures.
  internal static var noSignaturesMessage: String {
    text("verify.errorNoSignatures", "The document carries no signatures.")
  }

  /// The message when no trusted list has been read, so no anchor exists.
  internal static var noTrustedListsMessage: String {
    text(
      "verify.errorNoTrustedLists",
      "The EU trusted lists have not been fetched yet, so no certificate chain can be verified.")
  }

  private static var unreadableMessage: String {
    text("verify.errorUnreadable", "The document could not be read.")
  }

  @Published internal var phase = Phase.idle

  /// The verified file's name, for the report heading.
  @Published internal var documentName = ""

  /// The running verification, cancelled by `reset()` and by a newer verification.
  internal var verification: Task<Void, Never>?

  /// The current verification's generation.
  internal var generation = 0

  /// Loader for a detached `.p7s` waiting for the user to choose its content file.
  internal var pendingDetachedSignatureLoad: (@Sendable () throws -> Data)?

  internal let dependencies: Dependencies

  internal convenience init() {
    self.init(dependencies: .live)
  }

  internal init(dependencies: Dependencies) {
    self.dependencies = dependencies
  }

  internal static func message(
    for failure: DocumentVerification.Failure
  ) -> String {
    switch failure {
    case .notAPdf, .noSignatures:
      Self.noSignaturesMessage

    case .unreadable:
      Self.unreadableMessage

    case .detachedContentRequired:
      Self.detachedContentRequiredMessage

    case .unsupportedProfile:
      text("verify.errorUnsupported", "The signature profile is not supported.")
    }
  }

  nonisolated internal static func readSecurityScoped(_ url: URL) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer {
      if scoped { url.stopAccessingSecurityScopedResource() }
    }
    return try Data(contentsOf: url)
  }

  private static func text(
    _ key: StaticString,
    _ fallback: String.LocalizationValue
  ) -> String {
    String(localized: key, defaultValue: fallback, table: "DocumentSigning")
  }

  /// The live answer for one path certificate.
  nonisolated private static func liveStatus(
    of query: DocumentVerification.RevocationQuery
  ) async -> ValidationMaterialCollector.StatusEvidence? {
    guard let facts = CertificateFacts(der: query.certificate) else { return nil }
    do {
      return try await ValidationMaterialCollector.status(
        of: query.certificate,
        facts: facts,
        under: query.issuer,
        at: Date(),
        dependencies: .live
      )
    } catch let revoked as AuthenticatedRevocation {
      return revoked.evidence
    } catch {
      return nil
    }
  }

  /// The outcome of reading and verifying one document under `anchors`.
  nonisolated private static func outcome(
    _ load: @Sendable () throws -> Data,
    anchors: TrustAnchors,
    verify: @Sendable (Data, TrustAnchors) throws -> DocumentVerification.DocumentReport
  ) -> Result<DocumentVerification.DocumentReport, DocumentVerification.Failure> {
    guard let document = try? load() else { return .failure(.unreadable) }
    if AsicVerification.isZipArchive(document), !AsicVerification.isAsicContainer(document) {
      return .failure(.noSignatures)
    }
    do {
      let report = try verify(document, anchors)
      guard !report.signatures.isEmpty else { return .failure(.noSignatures) }
      return .success(report)
    } catch let failure as DocumentVerification.Failure {
      return .failure(failure)
    } catch {
      return .failure(.unreadable)
    }
  }

  private static func missingAnchorsMessage(
    _ failure: TrustedListStore.RefreshFailure,
    load: @escaping @Sendable () throws -> Data,
    verify: @escaping @Sendable (Data, TrustAnchors) throws -> DocumentVerification.DocumentReport
  ) async -> String {
    let anchorless = await Task.detached(priority: .userInitiated) {
      Self.outcome(load, anchors: .empty, verify: verify)
    }.value
    if case .failure(let unsigned) = anchorless {
      return Self.message(for: unsigned)
    }
    return failure == .offline ? Self.offlineWithoutTrustedListsMessage : Self.noTrustedListsMessage
  }

  internal static func needsLiveRevocation(
    _ entry: DocumentVerification.SignatureEntry
  ) -> Bool {
    guard case .judged(let report) = entry else { return false }
    return !report.pendingRevocationQueries.isEmpty
  }

  /// Verifies the document at one picked location.
  internal func verify(url: URL) {
    start(name: url.lastPathComponent) {
      try Self.readSecurityScoped(url)
    }
  }

  /// Verifies one document already in memory.
  internal func verify(document: Data, name: String) {
    start(name: name) { document }
  }

  /// Returns the screen to the picker and stops any verification.
  internal func reset() {
    verification?.cancel()
    verification = nil
    pendingDetachedSignatureLoad = nil
    generation += 1
    phase = .idle
    documentName = ""
  }

  /// Starts one verification, superseding any running one.
  private func start(name: String, load: @escaping @Sendable () throws -> Data) {
    verification?.cancel()
    pendingDetachedSignatureLoad = nil
    generation += 1
    let current = generation
    documentName = name
    phase = .verifying
    let verifier = dependencies.verify
    let anchorSource = dependencies.anchors
    verification = Task { [weak self] in
      let anchors: TrustAnchors
      switch await anchorSource() {
      case .success(let read):
        anchors = read

      case .failure(let failure):
        let message = await Self.missingAnchorsMessage(failure, load: load, verify: verifier)
        guard let self, !Task.isCancelled, generation == current else { return }
        phase = .failed(message)
        return
      }
      let outcome = await Task.detached(priority: .userInitiated) {
        Self.outcome(load, anchors: anchors, verify: verifier)
      }.value
      await self?.finishVerification(outcome, generation: current, detachedLoader: load)
    }
  }
}

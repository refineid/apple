// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import CardCore
import Foundation

/// Detached CAdES (`.p7s`) verification with an accompanying content file.
extension VerifyDocumentModel {
  nonisolated private static func detachedOutcome(
    loadSignature: @Sendable () throws -> Data,
    loadContent: @Sendable () throws -> Data,
    anchors: TrustAnchors,
    verifyDetached:
      @Sendable (Data, Data, TrustAnchors) throws -> DocumentVerification.DocumentReport
  ) -> Result<DocumentVerification.DocumentReport, DocumentVerification.Failure> {
    guard let signature = try? loadSignature(), let content = try? loadContent() else {
      return .failure(.unreadable)
    }
    do {
      let report = try verifyDetached(signature, content, anchors)
      guard !report.signatures.isEmpty else { return .failure(.noSignatures) }
      return .success(report)
    } catch let failure as DocumentVerification.Failure {
      return .failure(failure)
    } catch {
      return .failure(.unreadable)
    }
  }

  internal func finishVerification(
    _ outcome: Result<DocumentVerification.DocumentReport, DocumentVerification.Failure>,
    generation current: Int,
    detachedLoader: (@Sendable () throws -> Data)?
  ) async {
    guard !Task.isCancelled, generation == current else { return }
    switch outcome {
    case .success(let report):
      let rows = report.signatures.enumerated().map { index, entry in
        SignatureRow(
          rowIndex: index,
          generation: current,
          entry: entry,
          checking: Self.needsLiveRevocation(entry)
        )
      }
      phase = .report(rows, documentTimestamps: report.documentTimestamps)
      await checkRevocation(of: rows, generation: current)

    case .failure(.detachedContentRequired):
      pendingDetachedSignatureLoad = detachedLoader
      phase = .needsDetachedContent

    case .failure(let failure):
      phase = .failed(Self.message(for: failure))
    }
  }

  /// Verifies a detached CAdES signature at `signatureURL` against the
  /// signed content at `contentURL`.
  internal func verify(detachedSignatureURL signatureURL: URL, contentURL: URL) {
    startDetached(
      name: signatureURL.lastPathComponent,
      loadSignature: { try Self.readSecurityScoped(signatureURL) },
      loadContent: { try Self.readSecurityScoped(contentURL) }
    )
  }

  /// Verifies one detached CAdES signature already in memory.
  internal func verify(detachedSignature: Data, content: Data, name: String) {
    startDetached(
      name: name,
      loadSignature: { detachedSignature },
      loadContent: { content }
    )
  }

  /// Supplies the signed content file for a detached signature awaiting it.
  internal func attachDetachedContent(url: URL) {
    guard let loadSignature = pendingDetachedSignatureLoad else { return }
    let name = documentName
    startDetached(
      name: name,
      loadSignature: loadSignature,
      loadContent: { try Self.readSecurityScoped(url) }
    )
  }

  /// Supplies in-memory content bytes for a detached signature awaiting them.
  internal func attachDetachedContent(_ content: Data) {
    guard let loadSignature = pendingDetachedSignatureLoad else { return }
    let name = documentName
    startDetached(
      name: name,
      loadSignature: loadSignature,
      loadContent: { content }
    )
  }

  /// Starts verification of a detached CAdES signature paired with its content.
  private func startDetached(
    name: String,
    loadSignature: @escaping @Sendable () throws -> Data,
    loadContent: @escaping @Sendable () throws -> Data
  ) {
    verification?.cancel()
    pendingDetachedSignatureLoad = nil
    generation += 1
    let current = generation
    documentName = name
    phase = .verifying
    let verifyDetached = dependencies.verifyDetached
    let anchorSource = dependencies.anchors
    verification = Task { [weak self] in
      let anchors: TrustAnchors
      switch await anchorSource() {
      case .success(let read):
        anchors = read

      case .failure(let failure):
        let message =
          failure == .offline ? Self.offlineWithoutTrustedListsMessage : Self.noTrustedListsMessage
        guard let self, !Task.isCancelled, generation == current else { return }
        phase = .failed(message)
        return
      }
      let outcome = await Task.detached(priority: .userInitiated) {
        Self.detachedOutcome(
          loadSignature: loadSignature,
          loadContent: loadContent,
          anchors: anchors,
          verifyDetached: verifyDetached
        )
      }.value
      await self?.finishVerification(outcome, generation: current, detachedLoader: nil)
    }
  }

  internal func checkRevocation(of rows: [SignatureRow], generation current: Int) async {
    for row in rows where row.checking {
      guard case .judged(let report) = row.entry else { continue }
      var ocspResponses: [Data] = []
      var revocationLists: [Data] = []
      for query in report.pendingRevocationQueries {
        switch await dependencies.liveStatus(query) {
        case .ocsp(let response):
          ocspResponses.append(response)

        case .revocationList(let list):
          revocationLists.append(list)

        case nil:
          continue
        }
      }
      let updated = report.withLiveRevocation(
        ocspResponses: ocspResponses,
        revocationLists: revocationLists,
        now: dependencies.now()
      )
      guard
        !Task.isCancelled,
        generation == current,
        case .report(var shown, let stamps) = phase,
        let index = shown.firstIndex(where: { shownRow in
          shownRow.rowIndex == row.rowIndex && shownRow.generation == current
        })
      else {
        return
      }
      shown[index].entry = .judged(updated)
      shown[index].checking = false
      phase = .report(shown, documentTimestamps: stamps)
    }
  }
}

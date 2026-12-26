// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && os(macOS)

  import CardCore
  import Foundation

  /// Drives one archival signature from the command line, so the whole
  /// path can be exercised against a real card and real authorities
  /// without a hand on the window.
  ///
  /// PIN 2 stays local and is never echoed.
  internal enum DebugDocumentSignature {
    /// The environment variable carrying PIN2 for this run.
    private static let pinVariable = "REFINEID_PIN2"

    /// Signs the PDF at `path` and reports each step.
    internal static func report(path: String?) async -> DebugModeReport {
      guard let path else {
        return DebugModeReport(
          lines: ["--sign-document: expected a PDF path after the flag"],
          succeeded: false
        )
      }
      guard
        let pin2 = ProcessInfo.processInfo.environment[Self.pinVariable],
        !pin2.isEmpty
      else {
        return DebugModeReport(
          lines: ["--sign-document: set \(Self.pinVariable) to the card's PIN2"],
          succeeded: false
        )
      }
      let resolvedPath =
        path.hasPrefix("~/")
        ? NSHomeDirectory() + path.dropFirst()
        : path
      let source = URL(fileURLWithPath: resolvedPath)
      guard let document = try? Data(contentsOf: source) else {
        return DebugModeReport(
          lines: ["--sign-document: cannot read \(source.lastPathComponent)"],
          succeeded: false
        )
      }
      var lines = [
        "--sign-document: \(source.lastPathComponent), \(document.count) bytes",
        "--sign-document: credential provided via \(Self.pinVariable)",
      ]
      let outcome = await Self.signed(document, pin2: pin2, source: source)
      lines.append(contentsOf: outcome.lines)
      return DebugModeReport(lines: lines, succeeded: outcome.succeeded)
    }

    private static func signed(
      _ document: Data,
      pin2: String,
      source: URL
    ) async -> DebugModeReport {
      guard let request = await DebugCardManagementProbe.readerRequest(),
        let entry = Pin2Entry(digits: pin2)
      else {
        return DebugModeReport(
          lines: ["--sign-document: no eligible reader request"], succeeded: false)
      }
      let started = ContinuousClock.now
      do {
        let product = try await CardRequest.$current.withValue(request) {
          try await DocumentSigner.sign(
            document, named: source.lastPathComponent, reason: nil, location: nil,
            access: DocumentSigner.SigningAccess(
              pin2: entry, transport: .reader, cardAccessNumber: nil))
        }
        let destination = Self.destination(of: product, beside: source)
        try product.bytes.write(to: destination, options: .atomic)
        let line =
          "--sign-document: wrote \(destination.lastPathComponent), "
          + "\(product.bytes.count) bytes in "
          + TraceTiming.milliseconds(started.duration(to: .now)) + " ms"
          + (product.completion.shortfall.map { " - " + $0.notice } ?? "")
        return DebugModeReport(lines: [line], succeeded: true)
      } catch {
        return DebugModeReport(lines: ["--sign-document: failed: \(error)"], succeeded: false)
      }
    }

    /// Where `product` is written: beside `source`, named by its
    /// signature time and, below the long-term level, by its level.
    private static func destination(
      of product: DocumentSigner.Product,
      beside source: URL
    ) -> URL {
      SignDocumentModel.destination(
        for: source,
        at: product.signatureTimestampTime,
        format: .pades,
        marker: product.completion.shortfall?.nameMarker
          ?? SignedDocumentName.longTermMarker
      )
    }
  }

#endif

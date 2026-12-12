// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if os(macOS)

  import Foundation

  /// The verification of every document waiting in the Mac window, one
  /// `VerifyDocumentModel` per document, started together.
  ///
  /// It reads the documents and leaves the pile as it is, so a document
  /// verified here can be signed next without being dropped again.
  @MainActor
  internal final class QueuedDocumentVerification {
    /// One document and its verification.
    internal struct Item {
      /// Its place in the pile.
      internal let index: Int
      internal let document: URL
      internal let model: VerifyDocumentModel
    }

    internal let items: [Item]

    /// Starts verifying each of `documents` under `dependencies`.
    ///
    /// When a detached `.p7s` file and its corresponding content file
    /// (`<name>` alongside `<name>.p7s`) are both queued together, they
    /// are paired automatically and the content file is not verified a
    /// second time on its own.
    internal init(
      documents: [URL],
      dependencies: VerifyDocumentModel.Dependencies
    ) {
      let pairs = Self.pairedDetachedContent(in: documents)
      let consumedContent = Set(pairs.values)
      let entries = documents.filter { !consumedContent.contains($0) }
      items = entries.enumerated().map { index, document in
        Item(
          index: index, document: document, model: VerifyDocumentModel(dependencies: dependencies))
      }
      for item in items {
        if let contentURL = pairs[item.document] {
          item.model.verify(detachedSignatureURL: item.document, contentURL: contentURL)
        } else {
          item.model.verify(url: item.document)
        }
      }
    }

    /// Maps each `.p7s` in `documents` to a queued sibling content file whose
    /// filename matches the signature filename without its `.p7s` suffix.
    nonisolated private static func pairedDetachedContent(in documents: [URL]) -> [URL: URL] {
      var byName: [String: URL] = [:]
      for url in documents {
        byName[url.lastPathComponent] = url
      }
      var pairs: [URL: URL] = [:]
      for url in documents where url.pathExtension.lowercased() == "p7s" {
        let baseName = url.deletingPathExtension().lastPathComponent
        if let content = byName[baseName], content != url {
          pairs[url] = content
        }
      }
      return pairs
    }

    /// Whether the Verify button can run: a document is waiting and no
    /// signature is in flight.
    nonisolated internal static func isAvailable(queued: [URL], signing working: Bool) -> Bool {
      !queued.isEmpty && !working
    }

    /// Stops every verification still running.
    internal func cancel() {
      for item in items {
        item.model.reset()
      }
    }
  }

#endif

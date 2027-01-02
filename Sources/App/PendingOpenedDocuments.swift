// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_DOCUMENT_VERIFICATION

  import Foundation
  import Observation

  /// Holds document URLs delivered from Finder (`application(_:open:)`)
  /// until the Mac status window is ready to accept them into its pile.
  @MainActor
  @Observable
  internal final class PendingOpenedDocuments {
    internal static let shared = PendingOpenedDocuments()

    internal private(set) var urls: [URL] = []
    internal private(set) var revision = 0

    /// Whether `url` points to a local non-directory file.
    private static func isRegularLocalFile(_ url: URL) -> Bool {
      guard url.isFileURL, !url.hasDirectoryPath else { return false }
      if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
        values.isDirectory == true
      {
        return false
      }
      return true
    }

    /// Filters `incoming` to regular local files and queues them as one batch.
    @discardableResult
    internal func enqueue(_ incoming: [URL]) -> Bool {
      let regularFiles = incoming.filter(Self.isRegularLocalFile)
      guard !regularFiles.isEmpty else { return false }
      var seen = Set(urls.map(\.standardizedFileURL))
      let additions = regularFiles.filter { seen.insert($0.standardizedFileURL).inserted }
      guard !additions.isEmpty else { return false }
      urls.append(contentsOf: additions)
      revision &+= 1
      return true
    }

    /// Takes every queued URL, leaving the inbox empty.
    internal func take() -> [URL] {
      guard !urls.isEmpty else { return [] }
      let batch = urls
      urls = []
      return batch
    }
  }

#endif

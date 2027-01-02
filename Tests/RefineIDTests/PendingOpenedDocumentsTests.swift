// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_DOCUMENT_VERIFICATION

  import Foundation
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  @Suite
  internal struct PendingOpenedDocumentsTests {
    @Test("Filters non-file URLs and directories, deduplicates, and drains as one batch")
    internal func filtersDirectoriesAndDrainsBatch() throws {
      let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("PendingOpenedDocuments-\(UUID().uuidString)")
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: folder) }

      let pdf = folder.appendingPathComponent("Contract.pdf")
      let detached = folder.appendingPathComponent("Contract.pdf.p7s")
      try Data("pdf".utf8).write(to: pdf)
      try Data("p7s".utf8).write(to: detached)

      let folderWithoutTrailingSlash = URL(fileURLWithPath: folder.path, isDirectory: false)
      let remoteURL = try #require(URL(string: "https://example.com/Contract.pdf"))

      let inbox = PendingOpenedDocuments()
      #expect(!inbox.enqueue([folder, folderWithoutTrailingSlash, remoteURL]))
      #expect(inbox.urls.isEmpty)
      #expect(inbox.revision == 0)

      #expect(inbox.enqueue([pdf, detached, folderWithoutTrailingSlash, pdf]))
      #expect(inbox.urls == [pdf, detached])
      #expect(inbox.revision == 1)

      #expect(!inbox.enqueue([pdf]))
      #expect(inbox.revision == 1)

      let taken = inbox.take()
      #expect(taken == [pdf, detached])
      #expect(inbox.urls.isEmpty)
      #expect(inbox.take().isEmpty)
    }
  }

#endif

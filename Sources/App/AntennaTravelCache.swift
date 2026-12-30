// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import Observation
  import UIKit

  /// Local home presentation for one saved registration.
  ///
  /// The preview has no card credentials and can never supply an RAPP
  /// reply, a card operation, or proof that the card is present.
  @MainActor
  @Observable
  internal final class AntennaTravelCache {
    internal struct Preview: Codable, CustomReflectable {
      fileprivate let generation: UUID
      private let givenNames: String?
      private let surname: String?
      private let documentNumber: String?
      private let expiry: String?
      private let nationality: String?
      private let issuer: String?
      private let portrait: Data?
      private let signature: Data?

      internal var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }

      @MainActor
      internal init(generation: UUID, summary: TravelSummary) {
        self.generation = generation
        let fields = summary.details.values
        givenNames = fields[.givenNames]
        surname = fields[.surname]
        documentNumber = fields[.documentNumber]
        expiry = fields[.dateOfExpiry]
        nationality = fields[.nationality]
        issuer = fields[.issuingCountry]
        portrait = summary.media.loaded[.portrait]?.bytes
        signature = summary.media.loaded[.signature]?.bytes
      }

      @MainActor
      internal func summary(for current: UUID) -> TravelSummary? {
        guard generation == current else { return nil }
        let photo = portrait.flatMap(TravelDocumentImage.extract)
        let autograph = signature.flatMap(TravelDocumentImage.extract)
        guard photo?.bytes == portrait, autograph?.bytes == signature else { return nil }
        var values: [TravelDocumentFields.Field: String] = [.documentType: "TD1"]
        values[.givenNames] = givenNames
        values[.surname] = surname
        values[.documentNumber] = documentNumber
        values[.dateOfExpiry] = expiry
        values[.nationality] = nationality
        values[.issuingCountry] = issuer
        return TravelSummary(
          details: TravelDocumentPresentation(values: values),
          media: TravelDocumentMedia(portrait: photo, signature: autograph))
      }
    }

    internal static let shared = AntennaTravelCache()
    nonisolated private static let fileLock = NSLock()
    nonisolated private static let location = URL.applicationSupportDirectory
      .appending(path: "LocalIdentity", directoryHint: .isDirectory)
      .appending(path: "preview")
    nonisolated internal static var hasPreview: Bool {
      FileManager.default.fileExists(atPath: location.path)
    }

    @ObservationIgnored private var cached: (generation: UUID, summary: TravelSummary)?

    internal static func save(_ preview: Preview, to url: URL) throws {
      var directory = url.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      var protection = URLResourceValues()
      protection.isExcludedFromBackup = true
      try directory.setResourceValues(protection)
      let data = try PropertyListEncoder().encode(preview)
      try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    internal static func removeOrphan(at url: URL, keeping generation: UUID?) throws {
      if let generation {
        let data = try Data(contentsOf: url)
        let preview = try? PropertyListDecoder().decode(Preview.self, from: data)
        if preview?.generation == generation { return }
      }
      try FileManager.default.removeItem(at: url)
    }

    nonisolated internal static func discardPreview() -> Bool {
      fileLock.withLock {
        do {
          try FileManager.default.removeItem(at: location)
          return true
        } catch CocoaError.fileNoSuchFile {
          return true
        } catch {
          return false
        }
      }
    }

    /// The token extension can revoke a registration while the app is away.
    ///
    /// Compare the current generation inside the same lock used for saving.
    internal func reconcile() {
      guard UIApplication.shared.isProtectedDataAvailable else { return }
      Self.fileLock.withLock {
        let generation = PrimeStore.registration?.generation
        if cached?.generation != generation { cached = nil }
        guard Self.hasPreview else { return }
        do {
          try Self.removeOrphan(at: Self.location, keeping: generation)
        } catch {
          AppTrace.append("travel: preview cleanup pending")
        }
      }
    }

    internal func summary(
      for selection: DocumentRegistry.AntennaRegistration
    ) -> TravelSummary? {
      guard UIApplication.shared.isProtectedDataAvailable,
        selection.registration.numbering == .citizen,
        let generation = selection.registration.generation, selection.isCurrent
      else { return nil }
      if let cached, cached.generation == generation { return cached.summary }
      guard let data = try? Data(contentsOf: Self.location),
        let preview = try? PropertyListDecoder().decode(Preview.self, from: data),
        let result = preview.summary(for: generation), selection.isCurrent
      else { return nil }
      cached = (generation, result)
      return result
    }

    @discardableResult
    internal func remember(
      _ document: TravelDocumentData, for selection: DocumentRegistry.AntennaRegistration
    ) -> Bool {
      guard UIApplication.shared.isProtectedDataAvailable,
        selection.registration.numbering == .citizen,
        let generation = selection.registration.generation,
        document.hasVerifiedImages, selection.isCurrent
      else { return false }
      let summary = TravelSummary.verified(document)
      if cached?.generation == generation { return true }
      return Self.fileLock.withLock {
        guard selection.isCurrent else { return false }
        let preview = Preview(generation: generation, summary: summary)
        do {
          try Self.save(preview, to: Self.location)
        } catch {
          AppTrace.append("travel: could not persist preview")
          return false
        }
        cached = (generation, summary)
        return true
      }
    }

    /// The app clears its live copy whenever the home screen loses focus.
    internal func clear() {
      cached = nil
    }
  }
#endif

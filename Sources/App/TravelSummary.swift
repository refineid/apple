// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// Project the same verified images onto the home screen and details page.
  @MainActor
  internal struct TravelSummary {
    private static let sampleSize: CGFloat = 120
    private static let samples = TravelDocumentMedia(
      portrait: sampleImage("person.crop.rectangle"), signature: sampleImage("signature"))

    internal static var sample: Self {
      let name = DemoMode.shared.holderName.split(separator: " ", maxSplits: 1)
      let sampleDetails = TravelDocumentPresentation(values: [
        .surname: name.first.map(String.init) ?? "",
        .givenNames: name.dropFirst().joined(separator: " "),
        .dateOfBirth: "2000-02-01", .personalNumber: "TEST",
        .documentType: "TD1", .documentNumber: "SPECIMEN",
        .dateOfExpiry: "2030-10-09",
      ])
      return Self(details: sampleDetails, media: samples)
    }

    internal let details: TravelDocumentPresentation
    internal let media: TravelDocumentMedia

    internal var page: some View {
      TravelDocumentPage(details: details, media: media) { EmptyView() }
    }

    internal static func verified(_ document: TravelDocumentData) -> Self {
      Self(
        details: TravelDocumentPresentation(
          values: document.parsedMrz.map { TravelDocumentFields.project($0) } ?? [:]),
        media: TravelDocumentMedia(document: document))
    }

    private static func sampleImage(_ symbol: String) -> TravelDocumentImage? {
      let configuration = UIImage.SymbolConfiguration(pointSize: sampleSize)
      guard let icon = UIImage(systemName: symbol, withConfiguration: configuration) else {
        return nil
      }
      let data = UIGraphicsImageRenderer(size: icon.size).jpegData(withCompressionQuality: 1) {
        context in
        UIColor.white.setFill()
        context.fill(CGRect(origin: .zero, size: icon.size))
        icon.withTintColor(.systemBlue, renderingMode: .alwaysOriginal).draw(at: .zero)
      }
      return TravelDocumentImage.extract(from: data)
    }
  }

  extension TravelIdentity {
    @MainActor internal var summary: TravelSummary? {
      guard isCurrent else { return nil }
      switch source {
      #if REFINEID_LOCAL_CARD
        case .antenna(let selection):
          return AntennaTravelCache.shared.document(for: selection).map(TravelSummary.verified)
      #endif
      case .demonstration:
        return .sample
      case .reader(let tab, let certificate):
        let source = TravelDocumentReader.ReadSource.readerSlot(tab.slotName, tab.documentID)
        let document = DocumentRegistry.shared.cachedTravelDocument(
          for: source, expectedCertificate: certificate
        )
        return document.map(TravelSummary.verified)
      case .nameOnly:
        return nil
      }
    }
  }

#endif

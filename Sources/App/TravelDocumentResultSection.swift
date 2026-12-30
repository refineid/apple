// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Displays the portrait, signature and personal details of a travel document.
internal struct TravelDocumentResultSection: View {
  internal let document: TravelDocumentData
  @ObservedObject internal var model: TravelDocumentModel

  internal var body: some View {
    let values = document.parsedMrz.map { TravelDocumentFields.project($0) } ?? [:]
    #if os(iOS)
      TravelDocumentPage(
        details: TravelDocumentPresentation(values: values), media: model.media,
        loading: model.isReading, load: model.load
      ) { status }
      .id(model.activeSlotName)
    #else
      TravelDocumentImages(
        media: model.media, mrz: document.parsedMrz, loading: model.isReading, load: model.load
      )
      .id(model.activeSlotName)
      status
      if !values.isEmpty {
        TravelDocumentDetails(values: values)
      }
    #endif
  }

  @ViewBuilder private var status: some View {
    if model.isReading {
      TravelDocumentMeter(percentage: model.percentage)
    } else if let failure = model.failureMessage {
      CredentialOutcomeText(message: failure, tone: .failure)
        .accessibilityIdentifier("travelDocumentFailure")
    }
  }
}

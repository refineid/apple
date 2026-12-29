// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Displays the portrait, signature, and personal details of a read ICAO
/// Doc 9303 travel document, with explicit Save Portrait and Save Signature
/// export actions.
internal struct TravelDocumentResultSection: View {
  internal let document: TravelDocumentData
  @ObservedObject internal var model: TravelDocumentModel

  internal var body: some View {
    TravelDocumentImages(
      media: model.media, mrz: document.parsedMrz, loading: model.isReading, load: model.load
    )
    .id(model.activeSlotName)
    if model.isReading {
      TravelDocumentMeter(percentage: model.percentage)
    } else if let failure = model.failureMessage {
      CredentialOutcomeText(message: failure, tone: .failure)
        .accessibilityIdentifier("travelDocumentFailure")
    }
    if let mrz = document.parsedMrz {
      TravelDocumentDetails(values: TravelDocumentFields.project(mrz))
    }
  }
}

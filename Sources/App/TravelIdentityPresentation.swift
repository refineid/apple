// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import Observation

  /// A single opening owns the read, even when SwiftUI rebuilds the presentation.
  @MainActor
  @Observable
  internal final class TravelIdentityPresentation: Identifiable {
    internal let identity: TravelIdentity
    internal let model: TravelDocumentModel

    internal init(identity: TravelIdentity) {
      self.identity = identity
      switch identity.source {
      #if REFINEID_LOCAL_CARD
        case .antenna(let selected):
          model = TravelDocumentModel(expectedCertificate: selected.registration.certificate)
      #endif
      case .reader(_, let certificate):
        model = TravelDocumentModel(expectedCertificate: certificate)
      case .nameOnly, .demonstration:
        model = TravelDocumentModel()
      }
    }
  }
#endif

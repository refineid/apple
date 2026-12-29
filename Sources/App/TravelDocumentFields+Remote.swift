// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import RappEngine

  extension TravelDocumentFields {
    /// One mapping for the consent labels, the outgoing values and the received details.
    internal static func local(_ field: RappTravelDetail) -> Field {
      switch field {
      case .surname:
        .surname
      case .givenNames:
        .givenNames
      case .dateOfBirth:
        .dateOfBirth
      case .sex:
        .sex
      case .personalNumber:
        .personalNumber
      case .nationality:
        .nationality
      case .issuingCountry:
        .issuingCountry
      case .documentType:
        .documentType
      case .documentNumber:
        .documentNumber
      case .dateOfExpiry:
        .dateOfExpiry
      }
    }

    /// Resolve only the approved values.
    ///
    /// The raw MRZ stays on the reader.
    internal static func project(
      _ mrz: TravelDocumentMrz, fields: RappTravelRequest.Fields
    ) -> [RappTravelDetail: String] {
      var values: [RappTravelDetail: String] = [:]
      for field in RappTravelDetail.allCases where fields.contains(field.selection) {
        values[field] = value(local(field), from: mrz)
      }
      return values
    }
  }
#endif

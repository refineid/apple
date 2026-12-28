// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  /// The authenticated payload a completed requester operation yields.
  public enum RappRequesterResponse: Sendable, Equatable {
    case authenticationCertificate(Data)
    case signature(Data)
    case signatureCertificate(Data)
    case travel(RappTravelResult)
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A complete disclosure.
///
/// The peer reports matching group hashes, without
/// asserting issuer trust. Decode images with pixel bounds before display.
public struct RappTravelResult: Equatable, Sendable, CustomReflectable {
  /// DG7 membership in the same EF.SOD inventory used to check DG1.
  public enum SignatureAvailability: Equatable, Sendable {
    /// The document lists a displayed signature, which may be requested separately.
    case available
    /// The document does not list a displayed signature.
    case unavailable
  }

  // ITU-T T.81, T.800 and T.804 image marker bytes (§9.4).
  private static let marker: UInt8 = 255
  private static let startImage: UInt8 = 216
  private static let startCodestream: UInt8 = 79
  private static let imageSize: UInt8 = 81
  private static let signatureLength: UInt8 = 12
  private static let binaryCheck: UInt8 = 135
  private static let jpeg = [marker, startImage, marker]
  private static let jp2: [UInt8] =
    [0, 0, 0, signatureLength] + Array("jP  \r\n".utf8) + [binaryCheck] + Array("\n".utf8)
  private static let codestream = [marker, startCodestream, marker, imageSize]

  /// The complete encoded portrait when requested.
  public let portrait: Data?
  /// The complete handwritten signature image if requested and present.
  public let signature: Data?
  internal let manifest: TravelManifest
  /// Reported only for the complete text-only selection.
  ///
  /// This information grants no image access.
  public var signatureAvailability: SignatureAvailability? { manifest.signatureAvailability }
  /// Exactly the approved and available DG1 values.
  public var details: [RappTravelDetail: String] { manifest.details }
  /// Keeps document fields out of diagnostic reflection.
  public var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }

  /// Checks selection, lengths, text and image markers before transfer.
  public init?(
    request: RappTravelRequest,
    portrait: Data?,
    signature: Data?,
    signatureAvailability: SignatureAvailability? = nil,
    details: [RappTravelDetail: String] = [:]
  ) {
    guard
      let response = try? TravelManifest(
        portrait: portrait?.count, signature: signature?.count,
        signatureAvailability: signatureAvailability, details: details),
      response.answers(request),
      Self.supported(portrait), Self.supported(signature)
    else { return nil }
    self.portrait = portrait
    self.signature = signature
    self.manifest = response
  }

  private static func supported(_ image: Data?) -> Bool {
    guard let image else { return true }
    return [jpeg, jp2, codestream].contains { image.starts(with: $0) }
  }
}

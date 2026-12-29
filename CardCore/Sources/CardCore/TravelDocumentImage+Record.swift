// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension TravelDocumentImage {
  /// ISO/IEC 19794-5:2005, Image Data Type in the Image Information block.
  private enum ImageDataType: UInt8 {
    case jpeg = 0
    case jpeg2000 = 1

    var format: Format {
      switch self {
      case .jpeg:
        .jpeg
      case .jpeg2000:
        .jpeg2000
      }
    }
  }

  /// ISO/IEC 19794-5:2005 sections 5.4-5.7.
  ///
  /// Each facial information block includes its length and feature count.
  private static let facialHeader = Data("FAC\u{0}010\u{0}".utf8)
  private static let facialInformationSize = 20
  private static let imageInformationSize = 12
  private static let featurePointSize = 8

  internal static func extract(from data: Data, group: DataGroupNumber) -> Self? {
    switch group {
    case .dg2:
      portrait(data)
    case .dg7:
      try? displayedSignature(data)
    default:
      nil
    }
  }

  internal static func displayedSignature(_ data: Data) throws(DisplayedSignature.Failure) -> Self {
    guard let body = IcaoTlv.exact(data, tag: .signatureGroup) else {
      throw .notADataGroup
    }
    let bytes: Data
    do {
      bytes = try IcaoTlv(body).firstRecord(.displayedSignature)
    } catch {
      switch error {
      case .malformed:
        throw .notADataGroup
      case .missingFirstRecord:
        throw .noImage
      }
    }
    guard let image = encoded(bytes) else { throw .unsupportedImageFormat }
    return image
  }

  internal static func portrait(_ data: Data) -> Self? {
    guard let envelope = IcaoTlv.exact(data, tag: .portraitGroup),
      let group = IcaoTlv.exact(envelope, tag: .biometricGroup),
      let template = try? IcaoTlv(group).firstRecord(.biometricTemplate)
    else { return nil }
    var fields = IcaoTlv(template)
    guard fields.take(.firstHeader) != nil,
      let record = fields.take(.primitiveBlock), fields.isEmpty
    else { return nil }
    return firstFace(record)
  }

  /// Lengths are UInt32 and counts UInt16, both in network byte order.
  private static func firstFace(_ record: Data) -> Self? {
    let lengthSize = MemoryLayout<UInt32>.size
    let countSize = MemoryLayout<UInt16>.size
    guard record.starts(with: facialHeader) else { return nil }
    let body = record.dropFirst(facialHeader.count)
    guard body.count >= lengthSize + countSize,
      number(body.prefix(lengthSize)) == record.count
    else { return nil }

    let images = number(body.dropFirst(lengthSize).prefix(countSize))
    var rest = body.dropFirst(lengthSize + countSize)
    var first: Self?
    for _ in 0..<images {
      guard rest.count >= facialInformationSize else { return nil }
      let length = number(rest.prefix(lengthSize))
      guard length >= facialInformationSize, length <= rest.count else { return nil }
      let block = rest.prefix(length)
      let features = number(block.dropFirst(lengthSize).prefix(countSize))
      let metadata = block.dropFirst(facialInformationSize + featurePointSize * features)
      guard metadata.count > imageInformationSize else { return nil }
      if first == nil {
        // Image data type follows the face image type in the image information.
        guard let raw = metadata.dropFirst().first, let type = ImageDataType(rawValue: raw),
          let image = encoded(metadata.dropFirst(imageInformationSize)), image.format == type.format
        else { return nil }
        first = image
      }
      rest = rest.dropFirst(length)
    }
    return rest.isEmpty ? first : nil
  }
}

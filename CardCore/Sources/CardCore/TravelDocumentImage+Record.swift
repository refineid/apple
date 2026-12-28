// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension TravelDocumentImage {
  private static let facialHeader = Data("FAC\u{0}010\u{0}".utf8)
  private static let lengthSize = MemoryLayout<UInt32>.size
  private static let recordLength = 8..<12
  private static let imageCount = 12..<14
  private static let featureCount = 4..<6
  private static let facialInformationSize = 20
  private static let imageInformationSize = 12
  private static let featureSize = 8

  internal static func extract(from data: Data, group: DataGroupNumber) -> Self? {
    guard
      group == .dg2 && data.first == ImageValues.portraitTag
        || group == .dg7 && data.first == FineidValues.displayedSignatureTag
    else { return nil }
    return extract(from: data)
  }

  internal static func imagePayload(_ data: Data) -> Data? {
    switch data.first {
    case ImageValues.portraitTag:
      guard var envelope = exact(data, tag: Data([ImageValues.portraitTag])),
        let group = take(&envelope, tag: ImageValues.biometricGroup), envelope.isEmpty,
        var template = firstRecord(group, tag: ImageValues.biometricTemplate),
        take(&template, tag: ImageValues.firstHeader) != nil,
        let record = take(&template, tag: ImageValues.primitiveBlock), template.isEmpty
      else { return nil }
      return firstFace(Data(record))
    case FineidValues.displayedSignatureTag:
      let tag = Data([BerValues.twoByteTagIntroducer, FineidValues.biometricImageTag])
      guard let body = exact(data, tag: Data([FineidValues.displayedSignatureTag])) else {
        return nil
      }
      return firstRecord(body, tag: tag)
    default:
      return data
    }
  }

  /// Validate each ISO/IEC 19794-5 facial image block before returning the first one.
  private static func firstFace(_ record: Data) -> Data? {
    guard record.count >= imageCount.upperBound, record.starts(with: facialHeader),
      number(record[recordLength]) == record.count
    else { return nil }
    var cursor = imageCount.upperBound
    var first: Data?
    for _ in 0..<number(record[imageCount]) {
      guard cursor + facialInformationSize <= record.count else { return nil }
      let end = cursor + number(record[cursor..<(cursor + lengthSize)])
      let features = number(
        record[(cursor + featureCount.lowerBound)..<(cursor + featureCount.upperBound)])
      let info = cursor + facialInformationSize + featureSize * features
      let start = info + imageInformationSize
      guard start < end, end <= record.count else { return nil }
      if first == nil {
        let image = record[start..<end]
        let kind: UInt8 = image.starts(with: TravelDocumentValues.jpegMagic) ? 0 : 1
        guard record[info + 1] == kind else { return nil }
        first = Data(image)
      }
      cursor = end
    }
    return cursor == record.count ? first : nil
  }

  /// Every counted template must fit inside the parent with no trailing fields.
  private static func firstRecord(_ data: Data, tag: Data) -> Data? {
    var rest = data
    guard let count = take(&rest, tag: Data([DerValues.tagInteger])),
      count.count == 1, let total = count.first, total > 0,
      let first = take(&rest, tag: tag)
    else { return nil }
    for _ in 1..<total {
      guard take(&rest, tag: tag) != nil else { return nil }
    }
    return rest.isEmpty ? first : nil
  }

  private static func exact(_ data: Data, tag: Data) -> Data? {
    var rest = data
    guard let value = take(&rest, tag: tag), rest.isEmpty else { return nil }
    return value
  }

  private static func take(_ input: inout Data, tag: Data) -> Data? {
    guard input.starts(with: tag) else { return nil }
    var rest = input.dropFirst(tag.count)
    guard let first = rest.first else { return nil }
    rest = rest.dropFirst()
    var length = Int(first)
    if first & BerValues.longFormFlag != 0 {
      let count = Int(first & BerValues.longFormCountMask)
      guard (1...BerValues.longFormMaximumOctets).contains(count), rest.count >= count
      else { return nil }
      length = number(rest.prefix(count))
      rest = rest.dropFirst(count)
    }
    guard rest.count >= length else { return nil }
    input = rest.dropFirst(length)
    return rest.prefix(length)
  }
}

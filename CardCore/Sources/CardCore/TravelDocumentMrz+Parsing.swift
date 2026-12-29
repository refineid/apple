// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// TD1 and TD3 layout parsers and check-digit verifiers for ``TravelDocumentMrz``.
extension TravelDocumentMrz {
  internal static func parseTd1(_ data: Data, referenceDate: Date) -> Self? {
    let docSlice = slice(
      data,
      from: TravelDocumentValues.mrzTd1DocStart,
      to: TravelDocumentValues.mrzTd1DocCheckOffset
    )
    let birthEnd = TravelDocumentValues.mrzTd1BirthStart + TravelDocumentValues.mrzDateLength
    let birthSlice = slice(data, from: TravelDocumentValues.mrzTd1BirthStart, to: birthEnd)
    let expiryEnd = TravelDocumentValues.mrzTd1ExpiryStart + TravelDocumentValues.mrzDateLength
    let expirySlice = slice(data, from: TravelDocumentValues.mrzTd1ExpiryStart, to: expiryEnd)

    guard
      let number = td1DocumentNumber(in: data, first: docSlice),
      verifyTd1CheckDigits(data, birth: birthSlice, expiry: expirySlice),
      let parsedSex = Sex(mrzByte: data[TravelDocumentValues.mrzTd1SexOffset])
    else {
      return nil
    }

    let names = splitNames(
      slice(data, from: TravelDocumentValues.mrzTd1NameStart, to: TravelDocumentValues.mrzTd1Length)
    )
    return Self(
      format: .td1,
      documentType: trimFillers(
        slice(data, from: 0, to: TravelDocumentValues.mrzDocumentTypeLength)),
      issuingCountry: trimFillers(
        slice(
          data, from: TravelDocumentValues.mrzTd1CountryStart,
          to: TravelDocumentValues.mrzTd1DocStart)
      ),
      documentNumber: number,
      nationality: trimFillers(
        slice(
          data,
          from: TravelDocumentValues.mrzTd1NationalityStart,
          to: TravelDocumentValues.mrzTd1Optional2Start
        )
      ),
      surname: names.primary,
      givenNames: names.secondary,
      dateOfBirth: asciiString(birthSlice),
      sex: parsedSex,
      dateOfExpiry: asciiString(expirySlice),
      optionalData: td1OptionalData(from: data),
      referenceDate: referenceDate
    )
  }

  internal static func parseTd3(_ data: Data, referenceDate: Date) -> Self? {
    let values = TravelDocumentValues.self
    let docSlice = slice(data, from: values.mrzTd3DocStart, to: values.mrzTd3DocCheckOffset)
    let birthSlice = slice(data, from: values.mrzTd3BirthStart, to: values.mrzTd3BirthCheckOffset)
    let expirySlice = slice(
      data, from: values.mrzTd3ExpiryStart, to: values.mrzTd3ExpiryCheckOffset)
    let optionalSlice = slice(
      data, from: values.mrzTd3OptionalStart, to: values.mrzTd3OptionalCheckOffset)
    let optionalTrimmed = trimFillers(optionalSlice)

    guard
      verifyTd3CheckDigits(data, doc: docSlice, birth: birthSlice, expiry: expirySlice),
      verifyTd3OptionalCheckDigit(
        data, optionalSlice: optionalSlice, isEmpty: optionalTrimmed.isEmpty),
      let parsedSex = Sex(mrzByte: data[values.mrzTd3SexOffset])
    else {
      return nil
    }

    let names = splitNames(slice(data, from: values.mrzTd3NameStart, to: values.mrzTd3LineLength))
    let country = trimFillers(
      slice(data, from: values.mrzTd3CountryStart, to: values.mrzTd3NameStart))
    let nationality = trimFillers(
      slice(data, from: values.mrzTd3NationalityStart, to: values.mrzTd3BirthStart))
    return Self(
      format: .td3,
      documentType: trimFillers(slice(data, from: 0, to: values.mrzDocumentTypeLength)),
      issuingCountry: country,
      documentNumber: trimFillers(docSlice),
      nationality: nationality,
      surname: names.primary,
      givenNames: names.secondary,
      dateOfBirth: asciiString(birthSlice),
      sex: parsedSex,
      dateOfExpiry: asciiString(expirySlice),
      optionalData: optionalTrimmed.isEmpty ? nil : optionalTrimmed,
      referenceDate: referenceDate
    )
  }

  /// ICAO Doc 9303 Part 5, section 4.2.2 note j.
  ///
  /// A filler in the check position moves the rest of the number and its
  /// check digit into the first optional field.
  private static func td1DocumentNumber(in data: Data, first: Data) -> String? {
    let values = TravelDocumentValues.self
    let check = data[values.mrzTd1DocCheckOffset]
    if check != values.mrzFillerByte {
      return MrzAccessKey.checkDigitByte(for: first) == check ? trimFillers(first) : nil
    }
    let continuation = trimFillers(
      slice(data, from: values.mrzTd1Optional1Start, to: values.mrzTd1Line2Start))
    guard continuation.count > 1, let trailing = continuation.utf8.last,
      !first.contains(values.mrzFillerByte), !continuation.contains("<")
    else { return nil }
    let full = first + Data(continuation.utf8.dropLast())
    return MrzAccessKey.checkDigitByte(for: full) == trailing ? asciiString(full) : nil
  }

  private static func td1OptionalData(from data: Data) -> String? {
    let values = TravelDocumentValues.self
    let extended = data[values.mrzTd1DocCheckOffset] == values.mrzFillerByte
    let optional1 =
      extended
      ? ""
      : trimFillers(
        slice(data, from: values.mrzTd1Optional1Start, to: values.mrzTd1Line2Start))
    let optional2 = trimFillers(
      slice(
        data,
        from: TravelDocumentValues.mrzTd1Optional2Start,
        to: TravelDocumentValues.mrzTd1CompositeOffset
      )
    )
    let combined = [optional1, optional2].filter { !$0.isEmpty }.joined(separator: " ")
    return combined.isEmpty ? nil : combined
  }

  private static func verifyTd1CheckDigits(
    _ data: Data,
    birth: Data,
    expiry: Data
  ) -> Bool {
    let birthCheck = TravelDocumentValues.mrzTd1BirthStart + TravelDocumentValues.mrzDateLength
    let expiryCheck = TravelDocumentValues.mrzTd1ExpiryStart + TravelDocumentValues.mrzDateLength
    var composite = Data()
    composite.append(
      slice(
        data, from: TravelDocumentValues.mrzTd1DocStart, to: TravelDocumentValues.mrzTd1Line2Start)
    )
    composite.append(slice(data, from: TravelDocumentValues.mrzTd1BirthStart, to: birthCheck + 1))
    composite.append(slice(data, from: TravelDocumentValues.mrzTd1ExpiryStart, to: expiryCheck + 1))
    composite.append(
      slice(
        data,
        from: TravelDocumentValues.mrzTd1Optional2Start,
        to: TravelDocumentValues.mrzTd1CompositeOffset
      )
    )
    return MrzAccessKey.checkDigitByte(for: birth) == data[birthCheck]
      && MrzAccessKey.checkDigitByte(for: expiry) == data[expiryCheck]
      && MrzAccessKey.checkDigitByte(for: composite)
        == data[TravelDocumentValues.mrzTd1CompositeOffset]
  }

  private static func verifyTd3CheckDigits(
    _ data: Data,
    doc: Data,
    birth: Data,
    expiry: Data
  ) -> Bool {
    var composite = Data()
    composite.append(
      slice(
        data,
        from: TravelDocumentValues.mrzTd3DocStart,
        to: TravelDocumentValues.mrzTd3DocCheckOffset + 1
      )
    )
    composite.append(
      slice(
        data,
        from: TravelDocumentValues.mrzTd3BirthStart,
        to: TravelDocumentValues.mrzTd3BirthCheckOffset + 1
      )
    )
    composite.append(
      slice(
        data,
        from: TravelDocumentValues.mrzTd3ExpiryStart,
        to: TravelDocumentValues.mrzTd3OptionalCheckOffset + 1
      )
    )
    return MrzAccessKey.checkDigitByte(for: doc)
      == data[TravelDocumentValues.mrzTd3DocCheckOffset]
      && MrzAccessKey.checkDigitByte(for: birth)
        == data[TravelDocumentValues.mrzTd3BirthCheckOffset]
      && MrzAccessKey.checkDigitByte(for: expiry)
        == data[TravelDocumentValues.mrzTd3ExpiryCheckOffset]
      && MrzAccessKey.checkDigitByte(for: composite)
        == data[TravelDocumentValues.mrzTd3CompositeOffset]
  }

  private static func verifyTd3OptionalCheckDigit(
    _ data: Data,
    optionalSlice: Data,
    isEmpty: Bool
  ) -> Bool {
    let optionalCheck = data[TravelDocumentValues.mrzTd3OptionalCheckOffset]
    if isEmpty {
      return optionalCheck == TravelDocumentValues.mrzFillerByte
        || optionalCheck == TravelDocumentValues.asciiDigitZero
    }
    return MrzAccessKey.checkDigitByte(for: optionalSlice) == optionalCheck
  }

  private static func slice(_ data: Data, from start: Int, to end: Int) -> Data {
    Data(data[start..<end])
  }

  private static func splitNames(_ data: Data) -> (primary: String, secondary: String) {
    let raw = asciiString(data)
    guard let separator = raw.range(of: "<<") else { return (normalizeNamePart(raw), "") }
    return (
      normalizeNamePart(String(raw[..<separator.lowerBound])),
      normalizeNamePart(String(raw[separator.upperBound...]))
    )
  }

  private static func normalizeNamePart(_ part: String) -> String {
    part
      .replacingOccurrences(of: "<", with: " ")
      .split(separator: " ")
      .joined(separator: " ")
  }

  private static func trimFillers(_ data: Data) -> String {
    var end = data.count
    while end > 0, data[end - 1] == TravelDocumentValues.mrzFillerByte {
      end -= 1
    }
    return asciiString(Data(data[0..<end]))
  }

  private static func asciiString(_ data: Data) -> String {
    String(bytes: data, encoding: .ascii) ?? ""
  }
}

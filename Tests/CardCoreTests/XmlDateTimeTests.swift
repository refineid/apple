// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// The `xsd:dateTime` reader.
@Suite
internal struct XmlDateTimeTests {
  /// 2016-07-01T00:00:00Z as a Unix time.
  private static let regimeEnd: TimeInterval = 1_467_331_200

  /// Seconds in an hour.
  private static let hour: TimeInterval = 3_600

  @Test
  internal func utcFractionsAndOffsetsRead() {
    let expected = Date(timeIntervalSince1970: Self.regimeEnd)
    #expect(XmlDateTime.instant("2016-07-01T00:00:00Z") == expected)
    #expect(XmlDateTime.instant(" 2016-07-01T00:00:00.123Z\n") == expected)
    #expect(XmlDateTime.instant("2016-07-01T02:00:00.999+02:00") == expected)
    #expect(XmlDateTime.instant("2016-07-01T14:00:00+14:00") == expected)
    #expect(XmlDateTime.instant("2016-06-30T10:00:00-14:00") == expected)
    #expect(XmlDateTime.instant("2016-06-30T20:30:00-03:30") == expected)
    #expect(XmlDateTime.instant("2016-07-01T00:00:00-00:00") == expected)
    #expect(XmlDateTime.instant("2016-07-01T02:00:00+02:00") == expected)
    #expect(XmlDateTime.instant("2016-06-30T23:00:00-01:00") == expected)
    #expect(XmlDateTime.instant("2016-07-01T01:00:00Z") == expected.addingTimeInterval(Self.hour))
  }

  @Test("The instant includes the zone and requires a real day")
  internal func leapYear() {
    #expect(XmlDateTime.instant("2016-02-29T23:30:00Z") != nil)
    #expect(
      XmlDateTime.instant("2016-03-01T01:00:00+01:30")
        == XmlDateTime.instant("2016-02-29T23:30:00Z"))
    #expect(XmlDateTime.instant("2015-02-29T23:30:00Z") == nil)
  }

  @Test
  internal func malformedValuesAreRefused() {
    for text in [
      "", "2016-07-01", "2016-07-01 00:00:00Z", "2016-13-01T00:00:00Z", "2016-02-30T00:00:00Z",
      "2016-07-01T24:00:00Z", "2016-07-01T00:00:00+15:00", "2016-07-01T00:00:00+02:60",
      "16-07-01T00:00:00Z", "0000-01-01T00:00:00Z", "2016-07-01T00:00:00",
      "2016-07-01T00:00:00.1", "2016-07-01T00:00:00+14:01",
      "2016-07-01T00:00:00-14:01", "2016-07-01T00:00:00.1+02:00Z",
      "2016-07-01T00:00:00.\u{661}Z", "2016-07-01T00:00:00.+02:00",
      "2016-07-01T00:00:00+01:00:00", "2016-07-01T00:00:00Z+00:00",
      "2016-07-01T00:00:60Z", "2016-02-29T00:00:00+01:6",
    ] {
      #expect(XmlDateTime.instant(text) == nil, "\(text) was read")
    }
  }
}

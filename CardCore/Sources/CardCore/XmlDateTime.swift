// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Read an instant from a trusted list (ETSI TS 119 612 section 5.1.3).
///
/// Issuers specify UTC to whole seconds. As in the Core reader, normalize
/// explicitly zoned xsd:dateTime values to this precision on input. A
/// floating wall time does not identify an instant.
internal enum XmlDateTime {
  /// XML Schema Part 2 section 3.2.7.3 bounds an offset at 14:00.
  private static let maximumOffsetHours = 14
  private static let minutesPerHour = 60
  private static let secondsPerMinute = 60

  private static let calendar: Calendar = {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = .gmt
    return gregorian
  }()

  /// The supported four-digit calendar and clock grammar.
  internal static func instant(_ text: String) -> Date? {
    let pattern =
      #/
      (?<year>[0-9]{4})-(?<month>[0-9]{2})-(?<day>[0-9]{2})
      T(?<hour>[0-9]{2}):(?<minute>[0-9]{2}):(?<second>[0-9]{2})
      (?:\.[0-9]+)?
      (?:Z|(?<sign>[+-])(?<zoneHour>[0-9]{2}):(?<zoneMinute>[0-9]{2}))
      /#
    guard let local = XadesXmlParser.trimmed(text).wholeMatch(of: pattern),
      let year = Int(local.year), year > 0,
      let month = Int(local.month), let day = Int(local.day),
      let hour = Int(local.hour), let minute = Int(local.minute), let second = Int(local.second)
    else { return nil }

    let components = DateComponents(
      year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    guard components.isValidDate(in: Self.calendar), let date = Self.calendar.date(from: components)
    else { return nil }

    guard let sign = local.sign else { return date }
    guard let hours = local.zoneHour.flatMap({ Int($0) }),
      let minutes = local.zoneMinute.flatMap({ Int($0) }),
      minutes < Self.minutesPerHour,
      hours < Self.maximumOffsetHours || (hours == Self.maximumOffsetHours && minutes == 0)
    else { return nil }
    let east = TimeInterval((hours * Self.minutesPerHour + minutes) * Self.secondsPerMinute)
    return date.addingTimeInterval(sign == "-" ? east : -east)
  }
}

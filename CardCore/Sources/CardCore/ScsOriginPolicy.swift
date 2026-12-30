// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Validation and display sanitization for SCS `Origin` and `Host`
/// headers (DVV SCS specification v1.3 §2.1; RFC 6454).
public enum ScsOriginPolicy {
  /// Refuse invalid, non-HTTPS and ambiguous authorities before prompting.
  public static func refusal(forPresentOrigin origin: String) -> String? {
    do {
      _ = try ScsWebOrigin(origin)
      return nil
    } catch {
      return error.rawValue
    }
  }

  /// Keep every octet of an accepted origin visible to the holder.
  public static func sanitizedForDisplay(_ origin: String?) -> String? {
    guard let origin else { return nil }
    return (try? ScsWebOrigin(origin))?.serialized ?? "(invalid Origin)"
  }

  /// Strips control and bidirectional scalars from a cardholder subject
  /// summary so card data cannot inject prompt lines or reorder text.
  public static func sanitizedSignerName(_ summary: String?) -> String? {
    guard let summary else { return nil }
    let filtered = summary.unicodeScalars.filter { scalar in
      !isHidden(scalar)
    }
    let cleaned = String(String.UnicodeScalarView(filtered))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? nil : cleaned
  }

  /// Safe `Access-Control-Allow-Origin` header value: echoes a valid
  /// `https://` origin, `"*"` when no origin was sent, or `"null"` when
  /// the caller sent an invalid or control-carrying origin.
  public static func reflectedCorsOrigin(_ origin: String?) -> String {
    guard let origin else { return "*" }
    guard refusal(forPresentOrigin: origin) == nil else { return "null" }
    return origin
  }

  /// Whether `host` names the loopback SCS endpoint (`127.0.0.1` or
  /// `localhost`, with or without `:53952`).
  public static func isAllowedHostHeader(_ host: String) -> Bool {
    if host.unicodeScalars.contains(where: { scalar in
      isHidden(scalar) || !scalar.isASCII
    }) {
      return false
    }
    let normalized = host.lowercased()
    let portSuffix = ":\(ScsValues.port)"
    return [ScsValues.loopbackHost, ScsValues.localhost].contains { name in
      normalized == name || normalized == name + portSuffix
    }
  }

  /// Unicode UAX #44 categories and Default_Ignorable_Code_Point cover
  /// line separators, directional controls and invisible formatting.
  internal static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .control, .format, .lineSeparator, .paragraphSeparator:
      true

    default:
      scalar.properties.isDefaultIgnorableCodePoint
    }
  }
}

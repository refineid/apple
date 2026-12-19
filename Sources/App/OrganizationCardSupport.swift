// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Whether this build supports organization cards at all.
///
/// Set at build time by `FEATURE_ORGANIZATION_CARD`
/// (`Config/Features.xcconfig`): enabled across macOS and iOS builds.
/// The app and the token extension compile this source under the same
/// compilation condition, so the targets cannot disagree. A build
/// overriding the flag off refuses organization cards before any
/// credential is spent and leaves stored organization primes unread
/// and untouched.
internal enum OrganizationCardSupport {
  internal static var isEnabled: Bool {
    #if FEATURE_ORGANIZATION_CARD
      true
    #else
      false
    #endif
  }
}

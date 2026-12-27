// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import CardCore
#endif

/// The app's half of the shared extension trace.
///
/// The app drives a card directly on two paths the extensions never
/// touch - the Core NFC priming field and the status/diagnostic reads -
/// and those exchanges belong in the same buffer as the extension's, or
/// a priming failure and a mint failure cannot be read against each
/// other.
///
/// Only development builds write diagnostics. During a live NFC hold,
/// the channel records exchange lines in memory until the next message
/// or the end of the hold.
internal enum AppTrace {
  /// Appends a Debug trace line and flushes pending exchange records.
  internal static func append(_ line: @autoclosure () -> String) {
    #if DEBUG
      ExtensionTrace.append(line())
    #endif
  }
}

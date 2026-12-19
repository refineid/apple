// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Physical smart-card transport interface targeted by a harness command.
public enum HarnessInterface: String, CaseIterable, Equatable, Sendable {
  /// Contact ISO/IEC 7816 reader slot.
  case contact = "contact"

  /// Contactless ISO/IEC 14443 / PC/SC NFC slot.
  case nfc = "nfc"
}

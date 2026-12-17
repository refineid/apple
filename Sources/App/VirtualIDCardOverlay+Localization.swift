// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) || os(macOS)

  import Foundation

  internal func virtualCardLocalized(
    _ key: StaticString,
    defaultValue: String.LocalizationValue
  ) -> String {
    VirtualIDCardOverlayLocalization.localizedText(
      key,
      defaultValue: defaultValue)
  }

#endif

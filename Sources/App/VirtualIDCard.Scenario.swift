// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) || os(macOS)

  import CardCore

  extension VirtualIDCard.Scenario {
    internal var localizedName: String {
      VirtualIDCardOverlayLocalization.scenarioName(self)
    }
  }

#endif

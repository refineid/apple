// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

@main
internal struct NFCCardTimingApp: App {
  internal var body: some Scene {
    WindowGroup {
      NavigationStack {
        CardTimingView()
      }
    }
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

extension View {
  /// Keep one presentation across a phone's display changes.
  @MainActor
  @ViewBuilder
  internal func travelPresentation<Item: Identifiable, Content: View>(
    item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Content
  ) -> some View {
    #if os(iOS)
      if UIDevice.current.userInterfaceIdiom == .phone {
        fullScreenCover(item: item, content: content)
      } else {
        sheet(item: item, content: content)
      }
    #else
      sheet(item: item, content: content)
    #endif
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// The open document owns the export while its image controls move between panes.
internal struct TravelDocumentSave {
  internal var document: TravelDocumentImageExport?
  internal var filename = ""
  internal var isPresented = false
  internal var failed = false
}

extension View {
  internal func travelImageExporter(_ save: Binding<TravelDocumentSave>) -> some View {
    fileExporter(
      isPresented: save.isPresented,
      document: save.wrappedValue.document,
      contentType: save.wrappedValue.document?.contentType ?? .jpeg,
      defaultFilename: save.wrappedValue.filename
    ) { result in
      save.wrappedValue = TravelDocumentSave()
      if case .failure = result { save.wrappedValue.failed = true }
    }
  }
}

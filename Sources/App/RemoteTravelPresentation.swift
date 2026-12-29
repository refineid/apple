// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  /// Created by the opening gesture, never by rebuilding the view.
  @MainActor
  internal final class RemoteTravelPresentation: Identifiable {
    internal let scanner: RemoteTravelScanner
    internal let reads = RemoteTravelReads()

    internal init(scanner: RemoteTravelScanner) {
      self.scanner = scanner
    }
  }
#endif

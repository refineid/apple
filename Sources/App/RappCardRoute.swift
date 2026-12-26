// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD || os(iOS)
  /// Every dispatcher step inherits the selection made before joining the card queue.
  internal enum RappCardRoute {
    @TaskLocal internal static var current = CardSessionRoute.unavailable
  }
#endif

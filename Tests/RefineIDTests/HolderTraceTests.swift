// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation
import Testing

@testable import RefineIDTestHost

#if DEBUG
  @Suite("HolderTrace session formatting")
  internal struct HolderTraceTests {
    @Test("Unscoped line omits session ordinal")
    internal func formatsUnscopedLine() {
      let elapsed: TimeInterval = 1.25
      let formatted = HolderTrace.format(elapsed: elapsed, session: nil, line: "stream: listening")
      #expect(formatted == "[stream-holder   1.250] stream: listening")
    }

    @Test("Session-scoped line prefixes process-local ordinal")
    internal func formatsSessionScopedLine() {
      let elapsed: TimeInterval = 2.5
      let sessionOrdinal = 2
      let formatted = HolderTrace.format(
        elapsed: elapsed, session: sessionOrdinal, line: "session event established")
      #expect(formatted == "[stream-holder   2.500] #2 session event established")
    }
  }
#endif

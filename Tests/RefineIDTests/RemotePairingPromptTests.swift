// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD

  import CardCore
  import Testing

  @testable import RefineIDTestHost

  /// The phone code keeps only what a code holds.
  @MainActor
  @Suite
  internal struct RemotePairingPromptTests {
    @Test
    internal func typedCodeIsCanonicalized() {
      #expect(PairingCodeEntryField.limitedCode("7kx4m9") == "7KX4M9")
      #expect(PairingCodeEntryField.limitedCode("7K X4-M9") == "7KX4M9")
      #expect(PairingCodeEntryField.limitedCode("ol").isEmpty)
      #expect(PairingCodeEntryField.limitedCode("7KoX4") == "7KX4")
    }

    @Test
    internal func strayCharactersAreDroppedAlone() {
      #expect(PairingCodeEntryField.limitedCode("7K!X4") == "7KX4")
      #expect(PairingCodeEntryField.limitedCode("7KUX4") == "7KX4")
    }

    @Test
    internal func typedCodeStopsAtItsLength() {
      #expect(PairingCodeEntryField.limitedCode("7KX4M9AB") == "7KX4M9")
    }
  }

#endif

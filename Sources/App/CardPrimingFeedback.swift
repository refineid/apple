// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)

  import AudioToolbox
  import UIKit

  /// A single tap marks detection.
  @MainActor
  internal enum CardPrimingFeedback {
    /// A short click leaves room for the result of a fast read.
    private static let detectionSound: SystemSoundID = 1_104

    /// The pling iOS plays when a card finishes provisioning.
    ///
    /// The sound the holder already knows means the card is now set up.
    private static let successSoundName = "NFCCardComplete"

    /// The tone iOS plays when a card does not provision.
    ///
    /// The whole point of this one: it is the system's own sound for a
    /// card that did not work, so it reaches a holder who has already
    /// looked away and been shown Apple's checkmark.
    private static let failureSoundName = "NFCCardError"

    /// The bright tink, if the NFC pling is not on this system.
    private static let successFallbackID: SystemSoundID = 1_057

    /// The blunt alert tone, if the NFC failure tone is not.
    private static let failureFallbackID: SystemSoundID = 1_073

    internal static func detected() {
      UIImpactFeedbackGenerator(style: .medium).impactOccurred()
      AudioServicesPlaySystemSound(Self.detectionSound)
    }

    internal static func report(succeeded: Bool) {
      let generator = UINotificationFeedbackGenerator()
      generator.notificationOccurred(succeeded ? .success : .error)
      AudioServicesPlaySystemSound(
        succeeded
          ? UISoundLibrary.soundID(
            named: Self.successSoundName, fallback: Self.successFallbackID)
          : UISoundLibrary.soundID(
            named: Self.failureSoundName, fallback: Self.failureFallbackID))
    }
  }
#endif

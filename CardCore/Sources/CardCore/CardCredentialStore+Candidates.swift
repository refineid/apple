// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension CardCredentialStore {
  /// Every stored number to try, active offer first.
  ///
  /// A card answers with no individual identifier before PACE, so one
  /// stored number cannot be selected for it: the driver tries the
  /// first, and a refusal wipes them all.
  public static func cardAccessNumberCandidates() -> [CardCanOffer.Candidate] {
    #if os(macOS)
      var strings: [String] = []
      if let stored = accessNumberForOperation() {
        strings.append(stored)
      }
      for candidate in CardCanOffer.candidates()
      where !strings.contains(candidate.digits) {
        strings.append(candidate.digits)
      }
      return strings.compactMap { digits in
        CardAccessNumber(digits: digits).map { number in
          CardCanOffer.Candidate(digits: digits, number: number)
        }
      }
    #else
      guard let number = cardAccessNumber() else { return [] }
      return [CardCanOffer.Candidate(digits: "", number: number)]
    #endif
  }

  /// Whether any stored number exists to try before asking.
  ///
  /// The entry must only appear when this is false or the stored
  /// numbers just failed: showing it while a mint is in flight invites
  /// typing that disturbs the attempt.
  public static func hasStoredNumbers() -> Bool {
    !cardAccessNumberCandidates().isEmpty
  }

  /// The Mac driver retains only the number accepted by this personal chip.
  public static func rememberCan(_ verified: PersonalCardAccessNumber) {
    #if os(macOS)
      CardCanOffer.remember(verified)
    #endif
  }
}

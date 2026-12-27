// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security

/// Machine-use credentials are bound to an identified personal card.
///
/// The iOS Keychain item is device-only, non-synchronizable and available
/// only while unlocked. PINs never enter this store.
public enum CardCredentialStore {
  // MARK: Nested Types

  /// What the store currently holds.
  public struct Contents: Equatable, Sendable {
    // MARK: Properties

    /// Whether a card access number is stored.
    public let hasCardAccessNumber: Bool

    // MARK: Lifecycle

    /// Records what a store lookup found.
    public init(hasCardAccessNumber: Bool) {
      self.hasCardAccessNumber = hasCardAccessNumber
    }
  }

  // MARK: Static Properties

  /// Posted in-process whenever the stored CAN is explicitly removed.
  ///
  /// The app uses this to clear any visible copy immediately after the
  /// card rejects PACE. It is deliberately an event rather than polling.
  public static let cardAccessNumberDidInvalidate =
    Notification.Name("fi.refineid.card-access-number-did-invalidate")

  /// Keychain service the card credentials live under.
  internal static let service = "fi.refineid.credentials"

  /// Legacy unbound account for deletion only.
  internal static let cardAccessNumberAccount = "can"

  // MARK: Static Functions

  /// What is stored, without reading any secret.
  public static func contents() -> Contents {
    Contents(hasCardAccessNumber: selectedAccount.map(exists(account:)) ?? false)
  }

  /// An opaque name for the stored number: equal when the number is,
  /// never convertible back to digits.
  ///
  /// Lets the token driver remember "this exact number was refused by
  /// this card" across offers without holding digits, which is what
  /// stops a wrong number from being retried against the card for as
  /// long as it rests on the antenna.
  public static func cardAccessNumberFingerprint() -> Data? {
    let digits = accessNumberForOperation().map { Data($0.utf8) }
    guard let digits else { return nil }
    return Data(SHA256.hash(data: digits))
  }

  /// The opaque fingerprint of one number, for refusal latching.
  ///
  /// Never convertible back to digits, which is what stops a wrong
  /// number from being retried against the card for as long as it
  /// rests on the antenna.
  public static func fingerprint(canDigits: String) -> Data {
    Data(SHA256.hash(data: Data(canDigits.utf8)))
  }

  /// Withdraws the published number, and the configuration-store
  /// entry earlier versions published, which must not outlive them.
  public static func withdrawCardAccessNumberFromDriver() {
    #if os(macOS)
      CardCanOffer.withdraw()
      DriverConfiguredCredentials.withdraw()
    #endif
  }

  /// Records that the card refused the offered number, where the
  /// window that offered it can see - the token driver has no window
  /// of its own to say so in.
  public static func recordOfferedNumberRefusal() {
    #if os(macOS)
      CardCanOffer.recordRefusal()
    #endif
  }

  /// Whether the offered number stands refused by the card.
  public static func offeredNumberWasRefused() -> Bool {
    #if os(macOS)
      return CardCanOffer.refusalRecorded()
    #else
      return false
    #endif
  }

  /// Clears a recorded refusal, for the offer that succeeded.
  public static func clearOfferedNumberRefusal() {
    #if os(macOS)
      CardCanOffer.clearRefusal()
    #endif
  }

  /// The stored card access number.
  ///
  /// Reads without prompting: the number is printed on the card, and a
  /// prompt in front of it would cost the holder an interruption on
  /// every card setup for very little.
  public static func cardAccessNumber() -> CardAccessNumber? {
    accessNumberForOperation().flatMap(CardAccessNumber.init(digits:))
  }

  /// The keychain's own answer to "could the card access number be read
  /// from this process?", for when it could not.
  ///
  /// `cardAccessNumber()` answers nil for every reason there is, and the
  /// reasons want different things done about them: `errSecItemNotFound`
  /// is setup that has not happened, while a refusal is one process
  /// being unable to read what another one wrote. A caller that has
  /// already failed can say which it hit instead of guessing.
  /// Asks for the value, not merely the item: on macOS the two are
  /// different questions, because finding an item needs no authorization
  /// while reading its data is what the access control governs. A probe
  /// that omitted the data reported success for an item it could not
  /// actually read.
  public static func cardAccessNumberReadStatus() -> OSStatus {
    #if DEBUG
      if TestCredentialEnvironment.isTestMode {
        return accessNumberForOperation() != nil ? errSecSuccess : errSecItemNotFound
      }
    #endif
    guard let account = selectedAccount else { return errSecItemNotFound }
    var query = self.query(account: account)
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    return SecItemCopyMatching(query as CFDictionary, &item)
  }

  /// Builds a registration record from the same chip that accepted the CAN.
  public static func primedIdentity(
    verified: PersonalCardAccessNumber,
    certificate: Data,
    issuer: Data?,
    chipSerial: ChipSerial,
    activationCheck: PrimedIdentity.ActivationCheck,
    signatureCertificate: Data? = nil,
    signingCheck: PrimedIdentity.SigningCheck? = nil,
    printedSerial: PrintedSerial? = nil,
    cardNumbering: CredentialReferenceSet? = nil
  ) -> PrimedIdentity? {
    guard verified.chip == chipSerial else { return nil }
    var identity = PrimedIdentity(
      can: verified.number.storageValue,
      certificate: certificate,
      issuer: issuer,
      chipSerial: chipSerial,
      activationCheck: activationCheck,
      signatureCertificate: signatureCertificate,
      signingCheck: signingCheck,
      printedSerial: printedSerial,
      cardNumbering: cardNumbering)
    if cardNumbering == .citizen, let observed = verified.registration,
      observed.certificate == certificate, observed.serial.chip == chipSerial
    {
      identity?.loginSerial = observed.serial
    }
    return identity
  }

  /// Removes every remembered card access number this process can reach, the
  /// app's own copy, plus on macOS the offer and the per-card library.
  ///
  /// What a refused CAN costs: the card answers with no identifier
  /// before PACE, so every CAN in memory goes and the holder types the
  /// one printed on the card. The refusal marker stays for the window
  /// that is waiting for the verdict.
  public static func forgetEveryCardAccessNumber() {
    forgetSelectedNumber()
    #if os(macOS)
      CardCanOffer.forgetEveryNumber()
    #endif
    NotificationCenter.default.post(
      name: cardAccessNumberDidInvalidate,
      object: nil)
  }

  /// Removes the card access number, from the driver's copy as well.
  public static func forgetCardAccessNumber() {
    forgetSelectedNumber()
    NotificationCenter.default.post(
      name: cardAccessNumberDidInvalidate,
      object: nil)
    #if os(macOS)
      withdrawCardAccessNumberFromDriver()
    #endif
  }

}

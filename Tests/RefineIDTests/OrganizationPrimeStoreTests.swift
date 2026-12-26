// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import Foundation
  import Security
  import Testing

  @testable import CardCore
  @testable import RefineIDTestHost

  /// An organization prime kept under an answer to reset with no
  /// historical bytes, as the phone's own antenna reports one.
  @Suite(.serialized, DssGateFixtureScope())
  internal struct OrganizationPrimeStoreTests {
    /// A synthetic answer to reset that carries no historical bytes.
    private static let antennaAnswer = Data([0x3B, 0x00])

    /// Another such answer, naming another card model.
    private static let otherAnswer = Data([0x3B, 0x10, 0x11])

    /// A synthetic chip serial.
    private static let serialText = "XA1234567"

    @Test
    internal func legacyPrimeWithoutPublicationEvidenceCannotDecode() throws {
      let serial = try #require(ChipSerial(value: Self.serialText))
      let prime = try #require(
        OrganizationPrime(
          certificate: Data("synthetic".utf8), issuer: nil, signatureCertificate: nil,
          chipSerial: serial, activationCheck: .passed))
      let data = try JSONEncoder().encode(prime)
      var record = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      record.removeValue(forKey: "activationCheck")
      let old = try JSONSerialization.data(withJSONObject: record)
      #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(OrganizationPrime.self, from: old)
      }
    }

    @Test
    internal func anAnswerWithoutHistoricalBytesKeepsItsPrime() throws {
      try #require(TestCredentialEnvironment.isTestMode)
      #expect(AnswerToReset(bytes: Self.antennaAnswer)?.historicalBytes.isEmpty == true)
      #expect(AnswerToReset(bytes: Self.otherAnswer)?.historicalBytes.isEmpty == true)
      let chain = try CardAuthorityChainFixtures.make()
      let serial = try #require(ChipSerial(value: Self.serialText))
      defer { OrganizationPrimeStore.forget(serial: serial) }
      let prime = try #require(
        OrganizationPrime(
          certificate: chain.leaf, issuer: nil, signatureCertificate: nil, chipSerial: serial,
          activationCheck: .passed))

      #expect(
        OrganizationPrimeStore.store(prime, answerToReset: Self.antennaAnswer) == errSecSuccess)
      #expect(OrganizationPrimeStore.read(answerToReset: Self.antennaAnswer) == prime)
      #expect(OrganizationPrimeStore.storedPrimes().contains(prime))
      #expect(OrganizationPrimeStore.read(answerToReset: Self.otherAnswer) == nil)
      #expect(OrganizationPrimeStore.store(prime, answerToReset: Data()) == errSecParam)
      OrganizationPrimeStore.forget(serial: serial)
      #expect(OrganizationPrimeStore.read(answerToReset: Self.antennaAnswer) == nil)
      #expect(OrganizationPrimeStore.store(prime, answerToReset: Self.otherAnswer) == errSecSuccess)
      OrganizationPrimeStore.forgetAll()
      #expect(OrganizationPrimeStore.storedPrimes().isEmpty)
    }
  }

#endif

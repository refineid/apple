// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

@Suite("CPace PAKE over Ristretto255 conformance tests")
internal struct CpaceTests {
  /// Independent fixture sizes for RAPP section 6.1.1.
  private static let offerBytes = 32
  private static let wideBytes = 64
  private static let offer = Data(repeating: UInt8(ascii: "B"), count: offerBytes)
  private static let hash = Data(repeating: UInt8(ascii: "f"), count: offerBytes)
  private static let firstRandom = Data(repeating: UInt8(ascii: "A"), count: wideBytes)
  private static let secondRandom = Data(repeating: UInt8(ascii: "B"), count: wideBytes)

  @Test("RFC 9496 Appendix A.3 one-way map known answer test")
  internal func rfc9496OneWayMapVector() throws {
    let input = try Data(
      hex: """
        5d1be09e3d0c82fc538112490e35701979d99e06ca3e2b5b54bffe8b4dc772c1\
        4d98b696a1bbfb5ca32c436cc61c16563790306c79eaca7705668b47dffe5bb6
        """)
    let expected = "3066f82a1a747d45120d1740f14358531a8f04bbffe6a819f86dfe50f44a0a46"
    let point = try #require(RistrettoPoint.fromUniformBytes(input))
    #expect(point.compress().hex == expected)
  }

  @Test("KC2 replays the v26.12.29 corpus byte for byte on every transport")
  internal func kc2CorpusVectors() throws {
    let vectors = try CorpusFile.conformance(filePath: #filePath).cpaceKc2
    #expect(Set(vectors.map(\.transportProfile)) == [RappBleGattProfile.name, streamProfile])
    for vector in vectors {
      let offerHash = try Data(hex: vector.offerHashHex)
      let offerIdentifier = try Data(hex: vector.offerIdHex)
      let context = try cpaceKc2Context(
        offerHash: offerHash, transportProfile: vector.transportProfile,
        candidateIdentifier: vector.candidateIdentifier)
      #expect(context.hex == vector.contextHex, "\(vector.name) context")
      #expect(context.count == vector.contextLength, "\(vector.name) context length")
      let generator = try cpaceKc2Generator(
        code: vector.pairingCode, context: context, sid: offerIdentifier)
      #expect(generator.compress().hex == vector.generatorHex, "\(vector.name) generator")

      let initiator = try CpaceKc2Initiator(
        code: vector.pairingCode, context: context, offerIdentifier: offerIdentifier,
        randomBytes: try Data(hex: vector.testOnlyInitiatorRandomHex))
      #expect(initiator.stepOne.hex == vector.stepOneHex, "\(vector.name) step 1")
      let responder = try CpaceKc2Responder(
        code: vector.pairingCode, context: context, offerIdentifier: offerIdentifier,
        stepOne: initiator.stepOne, randomBytes: try Data(hex: vector.testOnlyResponderRandomHex))
      #expect(responder.stepTwo.hex == vector.stepTwoHex, "\(vector.name) step 2")
      let (stepThree, initiatorKey) = try initiator.processStepTwo(responder.stepTwo)
      #expect(stepThree.hex == vector.stepThreeHex, "\(vector.name) step 3")
      #expect(try responder.processStepThree(stepThree) == initiatorKey, "\(vector.name) PSK")
    }
  }

  @Test("KC2 refuses a wrong code at the responder tag")
  internal func kc2WrongCodeFailsAtResponderTag() throws {
    let context = try cpaceKc2Context(
      offerHash: Self.hash,
      transportProfile: streamProfile,
      candidateIdentifier: TransportRegistry.streamCandidateIdentifier)
    let initiator = try CpaceKc2Initiator(
      code: "7KX4M9", context: context, offerIdentifier: Self.offer,
      randomBytes: Self.firstRandom)
    let responder = try CpaceKc2Responder(
      code: "7KX4M8", context: context, offerIdentifier: Self.offer,
      stepOne: initiator.stepOne,
      randomBytes: Self.secondRandom)
    #expect(throws: RappCpaceError.confirmationTagMismatch) {
      try initiator.processStepTwo(responder.stepTwo)
    }
  }

  @Test("KC2 refuses a tampered initiator tag and malformed steps")
  internal func kc2RefusesTamperedSteps() throws {
    let context = try cpaceKc2Context(
      offerHash: Self.hash,
      transportProfile: streamProfile,
      candidateIdentifier: TransportRegistry.streamCandidateIdentifier)
    let initiator = try CpaceKc2Initiator(
      code: "7KX4M9", context: context, offerIdentifier: Self.offer,
      randomBytes: Self.firstRandom)
    let responder = try CpaceKc2Responder(
      code: "7KX4M9", context: context, offerIdentifier: Self.offer,
      stepOne: initiator.stepOne,
      randomBytes: Self.secondRandom)
    var stepThree = try initiator.processStepTwo(responder.stepTwo).stepThree
    stepThree[stepThree.startIndex] ^= 1
    #expect(throws: RappCpaceError.confirmationTagMismatch) {
      try responder.processStepThree(stepThree)
    }
    #expect(throws: RappCpaceError.malformedFrame) {
      try responder.processStepThree(stepThree.dropLast())
    }
    #expect(throws: RappCpaceError.invalidPoint) {
      try CpaceKc2Responder(
        code: "7KX4M9", context: context, offerIdentifier: Self.offer,
        stepOne: RistrettoPoint.identity.compress(),
        randomBytes: Self.secondRandom)
    }
    #expect(throws: RappCpaceError.invalidCode) {
      try CpaceKc2Initiator(
        code: "7kx4m9", context: context, offerIdentifier: Self.offer,
        randomBytes: Self.firstRandom)
    }
  }
}

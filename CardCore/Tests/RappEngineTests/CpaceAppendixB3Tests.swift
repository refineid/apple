// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Testing

@testable import RappEngine

/// Published SHA-512 and ristretto255 example, draft-irtf-cfrg-cpace-21 Appendix B.3.
@Suite
internal struct CpaceAppendixB3Tests {
  private static let generatorString = """
    11435061636552697374726574746f3235350850617373776f72646400000000\
    0000000000000000000000000000000000000000000000000000000000000000\
    0000000000000000000000000000000000000000000000000000000000000000\
    0000000000000000000000000000000000000000000000000000000000000000\
    180b415f696e69746961746f720b425f726573706f6e646572107e4b4791d6a8\
    ef019b936c79fb7f2c57
    """
  private static let generatorDigest = """
    da6d3ddc8802fca9058755ffd3ebde08a9c2c74945901a258482a288b6663af0\
    6bf645c93cd1c51512307199c80e84908916d983b34af77205f90851a657ee27
    """
  private static let generator = "222b6b195fe84b1652badb6f6a3ae3d24341e7306967f0b8115b40d5698c7e56"
  private static let partyAInput =
    "da3d23700a9e5699258aef94dc060dfda5ebb61f02a5ea77fad53f4ff0976d08"
  private static let partyAOutput =
    "d6bac480f2c386c394efc7c47adb9925dcd2630b64f240c50f8d0eec482b9157"
  private static let partyBInput =
    "d2316b454718c35362d83d69df6320f38578ed5984651435e2949762d900b80d"
  private static let partyBOutput =
    "3ea7e0b19560d7c0b0f5734f63b955286dfa8232b5ebe63324e2d9e7433f7258"
  private static let sharedPoint =
    "80b69a8a76457ab6a4d7f887a4bf6b55a2f80ac19c333f917a05fc9887c8b40f"
  private static let transcript = """
    20d6bac480f2c386c394efc7c47adb9925dcd2630b64f240c50f8d0eec482b91\
    5703414461203ea7e0b19560d7c0b0f5734f63b955286dfa8232b5ebe63324e2\
    d9e7433f725803414462
    """
  private static let isk = """
    b69effbf61b51d56401c0f65601abe428de8206feaaf0e32198896dcae7b35cd\
    2b38950a39dfd5d4a79164614c2984f7daa460b588c1e80c3fa2068af7900447
    """

  /// Appendix B.3 gives reduced little-endian inputs.
  ///
  /// Zero extension preserves their value in the wide RAPP sampler.
  private static func scalar(_ hex: String) throws -> CpaceScalar {
    let bytes = try Data(hex: hex)
    return try CpaceScalar(randomBytes: bytes + Data(repeating: 0, count: bytes.count))
  }

  @Test
  internal func everyIntermediateMatchesThePublishedExample() throws {
    let sid = try Data(hex: "7e4b4791d6a8ef019b936c79fb7f2c57")
    let channel = try Data(hex: "0b415f696e69746961746f720b425f726573706f6e646572")
    let input = cpaceGeneratorString(
      dsi: Data("CPaceRistretto255".utf8), prs: Data("Password".utf8),
      channelInfo: channel, sid: sid)
    #expect(input.hex == Self.generatorString)
    let digest = Data(SHA512.hash(data: input))
    #expect(digest.hex == Self.generatorDigest)
    let base = try #require(RistrettoPoint.fromUniformBytes(digest))
    #expect(base.compress().hex == Self.generator)

    let scalarA = try Self.scalar(Self.partyAInput)
    let scalarB = try Self.scalar(Self.partyBInput)
    let pointA = scalarA.multiplied(by: base)
    let pointB = scalarB.multiplied(by: base)
    #expect(pointA.compress().hex == Self.partyAOutput)
    #expect(pointB.compress().hex == Self.partyBOutput)
    let shared = scalarA.multiplied(by: pointB).compress()
    #expect(shared.hex == Self.sharedPoint)
    #expect(scalarB.multiplied(by: pointA).compress() == shared)
    let messages = cpaceTranscriptIR(
      partyAPublic: pointA.compress(), additionalDataA: Data("ADa".utf8),
      partyBPublic: pointB.compress(), additionalDataB: Data("ADb".utf8))
    #expect(messages.hex == Self.transcript)
    #expect(
      cpaceCalculateIsk(sid: sid, sharedPoint: shared, transcriptIR: messages).hex == Self.isk)
  }
}

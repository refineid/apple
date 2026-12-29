// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Testing

@testable import RappEngine

extension OperationBodyTests {
  @Test("All SCS forms match the independent wire bytes in both directions")
  internal func scsBodies() throws {
    let corpus = try Self.corpus()
    let inputs = corpus.fixedInputs
    let requests = try ScsFixture(inputs).requests()
    let names = corpus.vectors.map(\.name).filter { $0.hasPrefix("request-scs-") }
    #expect(Set(names) == Set(requests.keys.map { "request-scs-" + $0 }))
    #expect(corpus.refused.contains { $0.name.hasPrefix("request-scs-") })
    for (suffix, value) in requests {
      let name = "request-scs-" + suffix
      let request = try Self.request(inputs, .scsSign(value))
      let expected = try Self.expected(corpus, name)
      #expect(try Self.encoded(.operationRequest(request)) == expected, "\(name)")
      let parsed = try Self.received(
        .operationRequest, bodyHex: expected, nowMilliseconds: inputs.localStartMilliseconds)
      #expect(parsed == .operationRequest(request), "\(name)")
    }
  }

  @Test("SCS enforces both independent compact limits before transmission")
  internal func scsCompactBounds() throws {
    let inputs = try Self.corpus().fixedInputs
    let fixture = try ScsFixture(inputs)
    func compact(_ prefix: String) -> Data {
      Data(prefix.utf8)
        + Data(
          repeating: UInt8(ascii: "_"),
          count: RappScsRequest.maximumCompactBytes - prefix.utf8.count)
    }
    func begin(_ service: Data, _ input: Data) throws -> OperationRequest {
      let request = RappScsRequest(
        binding: fixture.binding(
          .authentication, .begin(serviceRequest: service, signingInput: input)),
        keyProfile: .ecdsaP256, algorithm: .ecdsaSha256,
        digest: Data(SHA256.hash(data: input)))
      return try Self.request(inputs, .scsSign(request))
    }
    let service = compact("e30.e30.")
    let input = compact("e30.")
    let extra = Data("AA".utf8)
    let maximum = try begin(service, input)
    let bytes = try Self.encoded(.operationRequest(maximum))
    #expect(
      try Self.received(
        .operationRequest, bodyHex: bytes, nowMilliseconds: inputs.localStartMilliseconds)
        == .operationRequest(maximum))
    #expect(throws: CardOperationError.invalidField(field: "begin")) {
      try begin(service + extra, input)
    }
    #expect(throws: CardOperationError.invalidField(field: "begin")) {
      try begin(service, input + extra)
    }
  }

  @Test("Direct and agreement challenges enforce the nonce bound")
  internal func scsNonceBounds() throws {
    let inputs = try Self.corpus().fixedInputs
    let fixture = try ScsFixture(inputs)
    func challenge(_ nonce: Data, execute: Bool) throws -> OperationRequest {
      let form: RappScsBinding.Form =
        execute
        ? .executeChallenge(nonce: nonce, agreement: fixture.agreement) : .challenge(nonce: nonce)
      let input = Data((inputs.origin + ";").utf8) + nonce
      let request = RappScsRequest(
        binding: fixture.binding(.authentication, form),
        keyProfile: .ecdsaP384, algorithm: .ecdsaSha384,
        digest: Data(SHA384.hash(data: execute ? input + Data(";syntheticKey".utf8) : input)))
      return try Self.request(inputs, .scsSign(request))
    }
    let longest = Data(repeating: UInt8(ascii: "~"), count: RappScsRequest.nonceBytes.upperBound)
    for execute in [false, true] {
      _ = try challenge(longest, execute: execute)
      #expect(throws: CardOperationError.invalidField(field: "nonce")) {
        try challenge(longest + Data(" ".utf8), execute: execute)
      }
    }
  }
}

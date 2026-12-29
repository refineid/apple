// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import Foundation
  import Testing

  @testable import CardCore
  @testable import RappEngine

  @Suite("Virtual SCS peers")
  internal struct VirtualScsSessionTests {
    private static let origin = "https://scs.example.test"

    @Test("The phone rejects invalid JOSE evidence and still verifies both direct roles")
    internal func directSignatures() async throws {
      try await Task.detached {
        let backend = try VirtualScsSession(origin: Self.origin).backend
        let auth = try #require(backend.certificateChain(for: .authentication).first)
        let qualified = try #require(backend.certificateChain(for: .qualified).first)
        let begin = ScsSignRequest(
          operation: .beginHandshake(.authentication, serviceRequest: Data("e30.e30.e30".utf8)),
          expectedLeaf: auth, hash: .sha384, data: Data("e30.e30".utf8), origin: Self.origin,
          deadline: .distantFuture)
        #expect(throws: ScsBackendFailure.self) { try backend.sign(begin) }
        let nonce = String(repeating: "A", count: RappScsRequest.nonceBytes.lowerBound)
        let challenge = ScsSignRequest(
          operation: .authenticationChallenge(serverKey: nil), expectedLeaf: auth, hash: .sha256,
          data: Data((Self.origin + ";" + nonce).utf8), origin: Self.origin,
          deadline: .distantFuture)
        let document = ScsSignRequest(
          operation: .document(serverKey: nil), expectedLeaf: qualified, hash: .sha512,
          data: Data("synthetic document".utf8), origin: Self.origin, deadline: .distantFuture)
        for request in [challenge, document] {
          let raw = try backend.sign(request)
          #expect(try request.verifiedSignature(raw) == raw)
        }
      }.value
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && canImport(RappEngine)
  @testable import CardCore
  import CryptoKit
  import Foundation
  import Testing

  extension ScsTransactionTests {
    @Test(
      "The virtual phone carries a single agreement across two encrypted SCS turns",
      arguments: [false, true])
    internal func virtualAgreement(qualified: Bool) async throws {
      try await Task.detached {
        try Self().checkVirtualAgreement(qualified: qualified)
      }.value
    }

    private func checkVirtualAgreement(qualified: Bool) throws {
      let paired = try VirtualScsSession(origin: Self.origin).backend
      let manager = ScsTransactionManager()
      let service = service()
      let response = manager.begin(
        compactJws: beginJws(service, keyusages: qualified ? ["nonRepudiation"] : []),
        origin: Self.origin, at: Date(), backend: paired)
      let key = try serviceKey(service, beginResponse: response.get())
      let nonce = String(repeating: "a", count: ScsValues.nonceMinimumLength)
      let challenge = Data((Self.origin + ";" + nonce + ";" + service.serverKeyB64).utf8)
      let documentDigest = Data(SHA384.hash(data: Data("synthetic document".utf8)))
      let request = try executeJwe(
        key: key,
        payload: [
          "version": "1.3", "hashAlgorithm": "SHA384", "signatureAlgorithm": "ECDSA",
          "contentType": qualified ? "digest" : "data",
          "signatureType": qualified ? "cms-pades" : "signature",
          "content": (qualified ? documentDigest : challenge).base64EncodedString(),
        ])
      let executed = try manager.execute(compactJwe: request, origin: Self.origin, backend: paired)
        .get()
      let opened = try ScsJsonWebEncryption.decrypt(compact: Data(executed.utf8), key: key).get()
      let json = try #require(try JSONSerialization.jsonObject(with: opened) as? [String: Any])
      #expect(json["status"] as? String == "ok")
      #expect(json["signatureAlgorithm"] as? String == "SHA384withECDSA")
      #expect(
        (try? manager.execute(compactJwe: request, origin: Self.origin, backend: paired).get())
          == nil)
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Testing

@testable import CardCore

/// Origin validation, display sanitization, SHA-256 consent formatting,
/// per-origin prompt rate limiting, and serial-bound leaf caching.
@Suite
internal struct ScsConsentAndPolicyTests {
  @Test
  internal func originPolicyAdmitsOnlyCleanHttpsWebOrigins() {
    #expect(ScsOriginPolicy.refusal(forPresentOrigin: "https://dvv.fineid.fi") == nil)
    #expect(ScsOriginPolicy.refusal(forPresentOrigin: "https://dvv.fineid.fi:8443") == nil)
    #expect(ScsOriginPolicy.refusal(forPresentOrigin: "https://[::1]:8443") == nil)

    for bad in [
      "http://dvv.fineid.fi",
      "HTTP://dvv.fineid.fi",
      "null",
      "file:///tmp/index.html",
      "https://trusted.fi@evil.example",
      "https://dvv.fineid.fi/path",
      "https://dvv.fineid.fi?query=1",
      "https://dvv.fineid.fi:0",
      "https://dvv.fineid.fi:65536",
      "https://dvv.fineid.fi\u{202E}if.live",
      "https://dvv.fineid.fi\r\nInjected: 1",
    ] {
      #expect(ScsOriginPolicy.refusal(forPresentOrigin: bad) != nil, "accepted \(bad)")
    }
  }

  @Test
  internal func promptAndCorsKeepOnlyCompleteValidatedOrigins() {
    let repeatedLabel = String(repeating: "a", count: 63)
    let prefix = "https://" + repeatedLabel + "."
    let suffix = "." + repeatedLabel + ".example:65535"
    for host in ["alpha", "bravo"] {
      let origin = prefix + host + suffix
      #expect(ScsOriginPolicy.refusal(forPresentOrigin: origin) == nil)
      #expect(ScsOriginPolicy.sanitizedForDisplay(origin) == origin)
      #expect(ScsOriginPolicy.reflectedCorsOrigin(origin) == origin)
    }
    #expect(ScsOriginPolicy.sanitizedForDisplay(nil) == nil)
    #expect(ScsOriginPolicy.reflectedCorsOrigin(nil) == "*")
    for invalid in [
      "https://evil.\u{202E}example", "https://evil.example\r\nAction: safe",
      "https://[bad]", "https://[::::]", "https://[::1%25en0]", "https://[::1]extra",
      "https://example:01", "https://example:+2", "https://example:65536",
      "https://0x7f000001", "https://127.0.0.0X1", "https://127.1", "https://0177.0.0.1",
      "https://service.example.", "https://-invalid.example", "https://invalid-.example",
      "https://256.0.0.1",
      prefix + "a" + repeatedLabel,
      prefix + repeatedLabel + "." + repeatedLabel + "." + repeatedLabel,
    ] {
      #expect(ScsOriginPolicy.refusal(forPresentOrigin: invalid) != nil)
      #expect(ScsOriginPolicy.sanitizedForDisplay(invalid) == "(invalid Origin)")
      #expect(ScsOriginPolicy.reflectedCorsOrigin(invalid) == "null")
    }
  }

  @Test
  internal func signerNamesExcludeFormatControlsAndDefaultIgnorables() {
    let controls =
      "\u{0}\u{1F}\u{7F}\u{85}\u{9F}\u{061C}\u{200B}\u{200F}\u{2028}\u{2029}"
      + "\u{202E}\u{2060}\u{2065}\u{2069}\u{FEFF}\u{00AD}\u{034F}\u{E0001}"
    #expect(ScsOriginPolicy.sanitizedSignerName(controls) == nil)
    let signer = "A" + controls + "a\u{308}"
    #expect(
      ScsOriginPolicy.sanitizedSignerName(signer)?.utf8.elementsEqual("Aa\u{308}".utf8) == true)
  }

  @Test
  internal func equivalentOriginsShareRefusalCooldown() {
    let limiter = ScsPromptRateLimiter()
    let now = Date()
    for (first, same) in [
      ("https://EXAMPLE.org", "https://example.org:443"),
      ("https://[::1]", "https://[0:0:0:0:0:0:0:1]"),
    ] {
      #expect(limiter.checkAndRecordPrompt(origin: first, at: now) == .allow)
      limiter.recordRefusal(origin: first, at: now)
      #expect(limiter.checkAndRecordPrompt(origin: same, at: now) != .allow)
    }
    #expect(limiter.checkAndRecordPrompt(origin: "https://example.org:8443", at: now) == .allow)
    #expect(limiter.checkAndRecordPrompt(origin: nil, at: now) == .allow)
    #expect(limiter.checkAndRecordPrompt(origin: "https://[bad]", at: now) != .allow)
  }

  @Test
  internal func fullLimiterKeepsExistingRefusalsUntilExpiry() {
    let limiter = ScsPromptRateLimiter()
    let start = Date()
    let first = "https://first.example"
    limiter.recordRefusal(origin: first, at: start)
    let now = start.addingTimeInterval(1)
    for index in 1..<ScsValues.promptMaxTrackedOrigins {
      let origin = "https://service-\(index).example"
      #expect(limiter.checkAndRecordPrompt(origin: origin, at: now) == .allow)
    }
    #expect(limiter.checkAndRecordPrompt(origin: first, at: now) != .allow)
    let next = "https://new.example"
    #expect(limiter.checkAndRecordPrompt(origin: next, at: now) != .allow)
    let later = now.addingTimeInterval(ScsValues.promptWindowSeconds)
    #expect(limiter.checkAndRecordPrompt(origin: next, at: later) == .allow)
  }

  @Test
  internal func lateRefusalSurvivesCapacityAndExpiryOfAnotherSite() {
    let limiter = ScsPromptRateLimiter(
      windowSeconds: 1, maximumPerWindow: 1, refusalCooldownSeconds: 10)
    let start = Date()
    let origin = "https://first.example"
    #expect(limiter.checkAndRecordPrompt(origin: origin, at: start) == .allow)
    let full = start.addingTimeInterval(1)
    for index in 0..<ScsValues.promptMaxTrackedOrigins {
      let site = "https://site-\(index).example"
      #expect(limiter.checkAndRecordPrompt(origin: site, at: full) == .allow)
    }
    limiter.recordRefusal(origin: origin, at: full)
    #expect(limiter.checkAndRecordPrompt(origin: origin, at: full.addingTimeInterval(1)) != .allow)
    #expect(limiter.checkAndRecordPrompt(origin: origin, at: full.addingTimeInterval(10)) == .allow)
  }

  @Test
  internal func consentDetailsIncludeExactSha256AndSanitizeSigner() {
    let payload = Data("contract-bytes-to-sign".utf8)
    let request = ScsSignRequest(
      operation: .document(serverKey: nil), expectedLeaf: ScsTestCertificate.make().der,
      hash: .sha256,
      data: payload,
      origin: "https://dvv.fineid.fi", deadline: .distantFuture
    )
    let expectedHex = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    #expect(request.sha256Hex == expectedHex)

    let details = ScsConsentDetails.format(
      origin: request.origin,
      purpose: request.purpose,
      signerName: "Matti\n\u{202E}Meikäläinen",
      sha256Hex: request.sha256Hex,
      bundle: .main
    )
    #expect(details.contains(expectedHex))
    #expect(!details.contains("\u{202E}"))
    #expect(details.split(separator: "\n").count == 4)
  }

  @Test
  internal func rateLimiterEnforcesWindowCapAndRefusalCooldown() {
    let limiter = ScsPromptRateLimiter(
      windowSeconds: 60,
      maximumPerWindow: 3,
      refusalCooldownSeconds: 10
    )
    let start = Date()
    let origin = "https://service.example"
    #expect(limiter.checkAndRecordPrompt(origin: origin, at: start) == .allow)
    #expect(limiter.checkAndRecordPrompt(origin: origin, at: start.addingTimeInterval(1)) == .allow)
    #expect(limiter.checkAndRecordPrompt(origin: origin, at: start.addingTimeInterval(2)) == .allow)
    if case .allow = limiter.checkAndRecordPrompt(origin: origin, at: start.addingTimeInterval(3)) {
      Issue.record("expected fourth prompt inside window to be throttled")
    }
    #expect(
      limiter.checkAndRecordPrompt(origin: "https://other.example", at: start.addingTimeInterval(3))
        == .allow
    )
    #expect(
      limiter.checkAndRecordPrompt(origin: origin, at: start.addingTimeInterval(61)) == .allow
    )

    limiter.recordRefusal(origin: origin, at: start.addingTimeInterval(62))
    if case .allow = limiter.checkAndRecordPrompt(origin: origin, at: start.addingTimeInterval(65))
    {
      Issue.record("expected cooldown after refusal")
    }
    #expect(
      limiter.checkAndRecordPrompt(origin: origin, at: start.addingTimeInterval(73)) == .allow
    )
  }

  @Test
  internal func leafCacheInvalidatesOnCardSerialChangeOrRemoval() throws {
    let firstCard = try #require(ChipSerial(value: "0102030405060708"))
    let secondCard = try #require(ChipSerial(value: "AABBCCDDEEFF0011"))
    let leafOne = Data([0x30, 0x01, 0x01])
    let leafTwo = Data([0x30, 0x01, 0x02])

    var cache = ScsLeafCache()
    cache.store(leaf: leafOne, for: .qualified, serial: firstCard)
    #expect(cache.cachedLeaf(for: .qualified, serial: firstCard) == leafOne)
    #expect(cache.cachedLeaf(for: .qualified, serial: secondCard) == nil)
    #expect(cache.cachedLeaf(for: .qualified, serial: firstCard) == nil)

    cache.store(leaf: leafTwo, for: .qualified, serial: secondCard)
    #expect(cache.cachedLeaf(for: .qualified, serial: secondCard) == leafTwo)
    cache.invalidate()
    #expect(cache.cachedLeaf(for: .qualified, serial: secondCard) == nil)
  }

  @Test
  internal func rejectsAReplySignedByAnotherKeyOrForOtherBytes() throws {
    let signer = ScsTestCertificate.make()
    let message = Data("request".utf8)
    let request = ScsSignRequest(
      operation: .document(serverKey: nil), expectedLeaf: signer.der,
      hash: .sha256, data: message, origin: "https://example.test", deadline: .distantFuture)
    let signature = try signer.key.signature(for: message).rawRepresentation
    let wrongKey = try ScsTestCertificate.make().key.signature(for: message).rawRepresentation
    let wrongData = try signer.key.signature(for: Data("other".utf8)).rawRepresentation
    #expect(try request.verifiedSignature(signature) == signature)
    for invalid in [wrongKey, wrongData, Data()] {
      #expect(throws: ScsBackendFailure.self) {
        try request.verifiedSignature(invalid)
      }
    }
  }

  @Test(arguments: [true, false])
  internal func rejectsExpiredOrMalformedRequestsBeforeSigning(malformed: Bool) throws {
    let signer = ScsTestCertificate.make()
    let scripted = ScriptedScsBackend(chain: [signer.der], algorithm: .ecdsa, signature: Data())
    let deadline: DispatchTime = malformed ? .distantFuture : .now()
    let state = ScsAgreedTransaction(
      key: SymmetricKey(size: .bits256), origin: "https://example.test",
      binding: try #require(scripted.documentBinding), purpose: .qualified,
      fingerprint: SHA256.hash(data: signer.der), algorithm: .ecdsa, serverKey: "test",
      lifetime: .init(createdAt: Date(), deadline: deadline))
    let body = try JSONSerialization.data(withJSONObject: [
      "version": "1.3", "content": malformed ? "!" : Data("doc".utf8).base64EncodedString(),
      "signatureAlgorithm": "ECDSA",
    ])
    let payload = try JSONDecoder().decode(ScsExecuteDocument.self, from: body)
    let result = ScsTransactionExecution.respond(payload: payload, state: state, backend: scripted)
    guard case .failure(let refusal) = result else {
      Issue.record("unexpected SCS signature")
      return
    }
    #expect(refusal.code == 400)
    #expect(scripted.signedData.isEmpty)
    if malformed { #expect(scripted.chainReads == 0) }
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import HardwareHarnessLib

@Suite("Offline client certificate probe")
internal struct HarnessLoginTests {
  private static let observation = Date(timeIntervalSinceReferenceDate: 0)
  private static let valid = observation...observation

  private static let custom = "https://probe.invalid:8443/path"
  // RFC 9110 section 4.2.2 and the explicitly selected test origin.
  private static let defaultHTTPSPort = 443
  private static let customPort = 8_443
  private static let host = "probe.invalid"
  private static let marker = "unexpected-marker"

  private static func probe(_ options: [String]) throws -> HarnessLogin {
    let parsed = try HarnessCommand.parse(["login"] + options)
    guard case .login(let probe) = parsed else { throw HarnessError.invalidUsage("Expected login") }
    return probe
  }

  private static func space(host: String, port: Int) -> URLProtectionSpace {
    URLProtectionSpace(
      host: host, port: port, protocol: "https", realm: nil,
      authenticationMethod: NSURLAuthenticationMethodClientCertificate)
  }

  private static func http(_ code: Int, url: URL) throws -> HTTPURLResponse {
    try #require(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
  }

  @Test
  internal func explicitDestinationsOnly() throws {
    let both = try Self.probe(["--site", "all", "-v"])
    #expect(both.verbose)
    #expect(
      both.targets.map(\.url.absoluteString) == [
        "https://card.refineid.fi", "https://tunnistus.suomi.fi",
      ])
    let card = try Self.probe(["--site", "card"])
    let identification = try Self.probe(["--site", "suomi"])
    #expect(!card.verbose)
    #expect(card.targets + identification.targets == both.targets)
    let direct = try Self.probe(["--verbose", "--site", Self.custom])
    #expect(direct.targets.map(\.url.absoluteString) == [Self.custom])
    let padded = try Self.probe(["--site", "https://probe.invalid:08443/path"])
    #expect(
      padded.targets.first?.matches(scheme: "https", host: Self.host, port: Self.customPort) == true
    )
  }

  @Test
  internal func rejectInvalidOptionsBeforeIdentityDiscovery() {
    let bad = [
      [], ["--site"], ["--site", ""], ["--verbose"], ["--site", "--verbose"],
      ["--site", "all", "--site", "card"], ["--site", "card", "-v", "-v"],
      ["--site", "card", Self.marker], ["--" + Self.marker],
      ["--site", "http://probe.invalid"], ["--site", "https://"],
      ["--site", "https://probe.invalid:+443/"], ["--site", "https://probe.invalid:/"],
      ["--site", "https://probe.invalid:\(UInt.max)0/"],
      ["--site", "https://%70robe.invalid/"],
      ["--site", "https://probe.invalid:0/"], ["--site", "https://probe.invalid:65536/"],
      ["--site", "https://\(Self.marker)@probe.invalid"],
      ["--site", "https://probe.invalid?\(Self.marker)"],
      ["--site", "https://probe.invalid#\(Self.marker)"],
      ["--site", "file:///test"], ["--site", "not-a-site"],
    ]
    for options in bad {
      do {
        _ = try HarnessCommand.parse(["login"] + options)
        Issue.record("Accepted an invalid destination")
      } catch {
        #expect(!String(describing: error).contains(Self.marker))
      }
    }
  }

  @Test
  internal func rechecksValidityAtEachOffer() throws {
    let target = try HarnessLogin.Target(label: "Synthetic", address: Self.custom)
    let correct = Self.space(host: Self.host, port: Self.customPort)
    for date in [Date.distantFuture, Date.distantPast] {
      var result = LoginSession.Result(target: target, validity: Self.valid)
      let accepted = result.allow(
        space: correct, previousFailures: 0, failure: nil, stillSelected: true, at: date)
      #expect(!accepted)
      #expect(!result.offered)
      #expect(result.blocked == .challenge)
    }
  }

  @Test
  internal func matchesOnlyTheChosenOriginOnce() throws {
    let target = try HarnessLogin.Target(label: "Synthetic", address: Self.custom)
    let correct = Self.space(host: Self.host.uppercased(), port: Self.customPort)
    var state = LoginSession.Result(target: target, validity: Self.valid)
    let offered = state.allow(
      space: correct, previousFailures: 0, failure: nil, stillSelected: true, at: Self.observation)
    #expect(offered)
    #expect(state.offered)
    let duplicate = state.allow(
      space: correct, previousFailures: 0, failure: nil, stillSelected: true, at: Self.observation)
    #expect(!duplicate)
    #expect(state.offered)
    #expect(state.blocked == .challenge)
    var retry = LoginSession.Result(target: target, validity: Self.valid)
    let retried = retry.allow(
      space: correct, previousFailures: 1, failure: nil, stillSelected: true, at: Self.observation)
    #expect(!retried)

    let invalid = [
      Self.space(host: "elsewhere.invalid", port: Self.customPort),
      Self.space(host: Self.host, port: Self.defaultHTTPSPort),
      URLProtectionSpace(
        host: Self.host, port: Self.customPort, protocol: "http", realm: nil,
        authenticationMethod: NSURLAuthenticationMethodClientCertificate),
      URLProtectionSpace(
        host: Self.host, port: Self.customPort, protocol: "https", realm: nil,
        authenticationMethod: NSURLAuthenticationMethodHTTPBasic),
      URLProtectionSpace(
        proxyHost: Self.host, port: Self.customPort, type: NSURLProtectionSpaceHTTPSProxy,
        realm: nil, authenticationMethod: NSURLAuthenticationMethodClientCertificate),
    ]
    for space in invalid {
      var mismatch = LoginSession.Result(target: target, validity: Self.valid)
      let unexpected = mismatch.allow(
        space: space, previousFailures: 0, failure: nil, stillSelected: true, at: Self.observation)
      #expect(!unexpected)
      let laterOffer = mismatch.allow(
        space: correct, previousFailures: 0, failure: nil, stillSelected: true, at: Self.observation
      )
      #expect(!laterOffer)
    }
    let direct = try HarnessLogin.Target(label: "Synthetic", address: "https://probe.invalid/")
    #expect(direct.matches(scheme: "https", host: Self.host, port: Self.defaultHTTPSPort))
    #expect(!direct.matches(target.url))
  }

  @Test
  internal func recordsOffersSeparatelyFromBlockedRedirectsAndChallenges() throws {
    let target = try HarnessLogin.Target(label: "Synthetic", address: Self.custom)
    let correct = Self.space(host: Self.host, port: Self.customPort)
    var state = LoginSession.Result(target: target, validity: Self.valid)
    // RFC 9110 sections 15.4.3 and 15.5.2.
    let found = 302
    let unauthorized = 401
    let redirect = try Self.http(found, url: target.url)
    var unchallenged = state
    unchallenged.blockRedirect(redirect)
    #expect(!unchallenged.offered)
    #expect(unchallenged.blocked == .redirect)
    #expect(unchallenged.status == found)
    #expect(!unchallenged.passed)
    let offered = state.allow(
      space: correct, previousFailures: 0, failure: nil, stillSelected: true, at: Self.observation)
    #expect(offered)
    var redirected = state
    redirected.blockRedirect(redirect)
    #expect(redirected.offered)
    #expect(redirected.blocked == .redirect)
    #expect(redirected.status == found)
    #expect(!redirected.passed)
    let message = redirected.summary(verbose: true)
    #expect(message.contains("offered"))
    #expect(message.contains("redirect blocked"))
    let basic = URLProtectionSpace(
      host: Self.host, port: Self.customPort, protocol: "https", realm: nil,
      authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
    let response = try Self.http(unauthorized, url: target.url)
    let allowed = state.allow(
      space: basic, previousFailures: 0, failure: response, stillSelected: true,
      at: Self.observation)
    #expect(!allowed)
    #expect(state.offered)
    #expect(state.blocked == .challenge)
    #expect(state.status == unauthorized)
    #expect(!state.passed)
    let other = try #require(URL(string: "https://elsewhere.invalid"))
    let foreign = try Self.http(found, url: other)
    state.record(foreign)
    #expect(state.status == unauthorized)
  }

  @Test
  internal func requireAnOfferAndTwoHundredClassStatus() throws {
    let target = try HarnessLogin.Target(label: "Synthetic", address: Self.custom)
    let correct = Self.space(host: Self.host, port: Self.customPort)
    // RFC 9110 sections 15.2 through 15.6, including both ends of success.
    let accepted = (start: 200, last: 299)
    let rejection = (informational: 199, redirect: 300, clientError: 403, serverError: 500)
    let failures = [
      rejection.informational, rejection.redirect, rejection.clientError, rejection.serverError,
    ]
    var offered = LoginSession.Result(target: target, validity: Self.valid)
    let authorized = offered.allow(
      space: correct, previousFailures: 0, failure: nil, stillSelected: true, at: Self.observation)
    #expect(authorized)
    #expect(!offered.passed)
    for status in failures {
      var result = offered
      result.record(try Self.http(status, url: target.url))
      #expect(!result.passed)
    }
    for status in [accepted.start, accepted.last] {
      let response = try Self.http(status, url: target.url)
      var unchallenged = LoginSession.Result(target: target, validity: Self.valid)
      unchallenged.record(response)
      #expect(!unchallenged.passed)
      var result = offered
      result.record(response)
      #expect(result.passed)
      let report = result.summary(verbose: true)
      #expect(!report.contains(Self.host))
      #expect(!report.contains("/path"))
      let denied = result.allow(
        space: correct, previousFailures: 1, failure: nil, stillSelected: true, at: Self.observation
      )
      #expect(!denied)
      #expect(!result.passed)
    }
  }
}

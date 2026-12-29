// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One ephemeral session per endpoint.
///
/// Never forward a client certificate
/// across redirects, proxy challenges or a second authentication attempt.
internal final class LoginSession: NSObject, URLSessionTaskDelegate {
  internal enum Block: String, Sendable {
    case challenge = "challenge refused"
    case redirect = "redirect blocked"
  }

  internal struct Result: Sendable {
    // RFC 9110, sections 15.3 and 15.4. Only the successful class is accepted.
    private static let successful = 200
    private static let redirection = 300

    private let target: HarnessLogin.Target
    private let validity: ClosedRange<Date>
    internal private(set) var offered = false
    internal private(set) var blocked: Block?
    internal private(set) var status: Int?

    internal var passed: Bool {
      guard let status else { return false }
      return offered && blocked == nil && (Self.successful..<Self.redirection).contains(status)
    }

    internal init(target: HarnessLogin.Target, validity: ClosedRange<Date>) {
      self.target = target
      self.validity = validity
    }

    internal mutating func allow(
      space: URLProtectionSpace,
      previousFailures: Int,
      failure: URLResponse?,
      stillSelected: @autoclosure () -> Bool,
      at date: @autoclosure () -> Date
    ) -> Bool {
      guard !offered, blocked == nil, previousFailures == 0, !space.isProxy(),
        space.authenticationMethod == NSURLAuthenticationMethodClientCertificate,
        target.matches(scheme: space.protocol, host: space.host, port: space.port),
        stillSelected(), validity.contains(date())
      else {
        blocked = .challenge
        record(failure)
        return false
      }
      offered = true
      return true
    }

    internal mutating func blockRedirect(_ response: HTTPURLResponse) {
      blocked = .redirect
      record(response)
    }

    internal mutating func record(_ received: URLResponse?) {
      guard let response = received as? HTTPURLResponse, let url = response.url,
        target.matches(url)
      else { return }
      status = response.statusCode
    }

    internal func summary(verbose: Bool) -> String {
      let outcome = passed ? "passed" : "failed"
      let report = "\(target.label) client certificate probe \(outcome)."
      guard verbose else { return report }
      let offer = offered ? "offered" : "no offer"
      let refusal = blocked.map { ", \($0.rawValue)" } ?? ""
      let http = status.map { "HTTP \($0)" } ?? "no response"
      return "\(report) Certificate \(offer)\(refusal), \(http)."
    }
  }

  private actor Observation {
    private let binding: LoginIdentity.Binding
    private var result: Result

    init(target: HarnessLogin.Target, binding: LoginIdentity.Binding) {
      self.binding = binding
      result = Result(target: target, validity: binding.profile.validity)
    }

    func offer(_ challenge: URLAuthenticationChallenge) -> Bool {
      result.allow(
        space: challenge.protectionSpace, previousFailures: challenge.previousFailureCount,
        failure: challenge.failureResponse, stillSelected: binding.isStillUnique(), at: Date())
    }

    func redirect(_ response: HTTPURLResponse) {
      result.blockRedirect(response)
    }

    func finish(_ response: URLResponse?) -> Result {
      result.record(response)
      return result
    }
  }

  private let target: HarnessLogin.Target
  private let credential: URLCredential
  private let state: Observation

  internal init(target: HarnessLogin.Target, identity: LoginIdentity) {
    self.target = target
    credential = identity.credential
    state = Observation(target: target, binding: identity.binding)
  }

  internal func perform() async -> Result {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    // A single GET has no reason to outlive the session's normal request budget.
    configuration.timeoutIntervalForResource = configuration.timeoutIntervalForRequest
    let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    // Only the headers matter. No response body or transport error is printed.
    do {
      let (_, response) = try await session.bytes(from: target.url)
      return await state.finish(response)
    } catch {
      // A refused challenge may already have supplied an HTTP response.
      return await state.finish(nil)
    }
  }

  internal func urlSession(
    _: URLSession,
    didReceive challenge: URLAuthenticationChallenge
  ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    let space = challenge.protectionSpace
    if space.authenticationMethod == NSURLAuthenticationMethodServerTrust {
      return (.performDefaultHandling, nil)
    }
    let permitted = await state.offer(challenge)
    return permitted ? (.useCredential, credential) : (.cancelAuthenticationChallenge, nil)
  }

  internal func urlSession(
    _ session: URLSession,
    task _: URLSessionTask,
    didReceive challenge: URLAuthenticationChallenge
  ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    await urlSession(session, didReceive: challenge)
  }

  internal func urlSession(
    _: URLSession,
    task _: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest _: URLRequest
  ) async -> URLRequest? {
    await state.redirect(response)
    return nil
  }
}

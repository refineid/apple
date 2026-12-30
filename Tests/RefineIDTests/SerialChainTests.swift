// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RefineIDTestHost

/// Bodies on the chain run in order, and a body calling back in proceeds.
@Suite
internal struct SerialChainTests {
  /// A log the bodies append to, read back in order.
  private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
      lock.lock()
      lines.append(line)
      lock.unlock()
    }

    func read() -> [String] {
      lock.lock()
      defer { lock.unlock() }
      return lines
    }
  }

  private static let firstHoldMs = 50

  @Test("Two bodies run one after the other in arrival order")
  internal func bodiesRunInOrder() async {
    let chain = SerialChain()
    let log = Log()
    async let first: Void = chain.run {
      log.append("first-start")
      try? await Task.sleep(for: .milliseconds(Self.firstHoldMs))
      log.append("first-end")
    }
    try? await Task.sleep(for: .milliseconds(1))
    async let second: Void = chain.run {
      log.append("second")
    }
    _ = await (first, second)
    #expect(log.read() == ["first-start", "first-end", "second"])
  }

  @Test("The PIN form has exclusive use from release through the end of its session")
  internal func readerSessionHandoff() async {
    let queue = SerialChain()
    let log = Log()
    let (released, signal) = AsyncStream<Void>.makeStream()
    let (ready, proceed) = AsyncStream<Void>.makeStream()
    let form = Task {
      await queue.withHandoff {
        log.append("release")
        signal.finish()
        for await _ in ready { break }
      } perform: { _ in
        log.append("read")
        return true
      }
    }
    for await _ in released { break }
    let lookup = Task { await queue.run { log.append("lookup") } }
    proceed.finish()
    let result = await form.value
    await lookup.value
    #expect(result == true)
    #expect(log.read() == ["release", "read", "lookup"])
  }

  @Test("A cancelled PIN form cannot start a session after a slow release")
  internal func cancelledFormStopsBeforeAcquisition() async {
    let queue = SerialChain()
    let (releasing, signal) = AsyncStream<Void>.makeStream()
    let (ready, proceed) = AsyncStream<Void>.makeStream()
    let form = Task {
      await queue.withHandoff {
        signal.finish()
        for await _ in ready { break }
      } perform: { _ in
        Issue.record("Opened a reader session after cancellation")
        return true
      }
    }
    for await _ in releasing { break }
    form.cancel()
    proceed.finish()
    let result = await form.value
    #expect(result == nil)
  }

  @Test("The reader worker sees cancellation during acquisition")
  internal func cancelledDuringAcquisition() async {
    let queue = SerialChain()
    let acquiring = AsyncStream<Void>.makeStream()
    let opened = AsyncStream<Void>.makeStream()
    let form = Task {
      await queue.withHandoff {
        await Task.yield()
      } perform: { handoff in
        acquiring.continuation.finish()
        for await _ in opened.stream { break }
        return handoff.isCancelled
      }
    }
    for await _ in acquiring.stream { break }
    form.cancel()
    opened.continuation.finish()
    let stopped = await form.value
    #expect(stopped == true)
  }

  @Test("A body that calls back into the chain completes instead of waiting for itself")
  internal func reentrantCallProceeds() async {
    let chain = SerialChain()
    let log = Log()
    let answer: Int = await chain.run {
      log.append("outer")
      let inner: Int = await chain.run {
        log.append("inner")
        return 1
      }
      return inner + 1
    }
    #expect(answer == 2)
    #expect(log.read() == ["outer", "inner"])
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

#if canImport(Darwin)
  import os
#endif

@Suite
internal struct NearFieldCancellationTests {
  private typealias Fakes = WarmNearFieldFakes
  private typealias Field = WarmNearField<Fakes.Field>

  private static func field(_ reader: Fakes.Reader) -> Field {
    Field(
      open: { _ in reader.open() }, clock: { reader.clock.read() },
      pace: nil,
      report: { _ in
        // Assert on card exchanges and the sheet.
      })
  }

  @Test
  internal func cancelledWhilePreparingNeverDispatches() async throws {
    let reader = Fakes.Reader(idleLifeMs: .max, fieldLifeMs: .max)
    let core = Self.field(reader)
    let reached = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let wait: @Sendable () async -> Void = {
      reached.continuation.finish()
      for await _ in resume.stream { break }
    }
    let task = Task {
      defer { reached.continuation.finish() }
      return await Fakes.$duringPreparation.withValue(wait) {
        await core.execute(opening: .organizationCard, operation: .authentication) { card, _ in
          card.sign()
        }
      }
    }
    for await _ in reached.stream { break }
    task.cancel()
    resume.continuation.finish()
    #expect(await task.value == nil)
    #expect(reader.card.work() == [.pace])
    let output = try #require(reader.latest?.sheetLines)
    #expect(!output.contains { $0.contains("100 %") || $0.contains(NearFieldMeter.failed) })
    #expect(await core.isWarm == false)
  }

  @Test
  internal func cancellationAfterDispatchIsTerminalWithoutSuccessOrReplay() async throws {
    let reader = Fakes.Reader(idleLifeMs: .max, fieldLifeMs: .max)
    let core = Self.field(reader)
    let result = await core.execute(opening: .organizationCard, operation: .authentication) {
      card, _ in
      guard card.verifyPin1() else { return Fakes.Outcome.refused }
      let outcome = card.sign()
      WebEidCancellation.acquisition?.trip()
      return outcome
    }
    #expect(result == .unanswered)
    #expect(reader.card.work() == [.pace, .verify, .sign])
    let output = try #require(reader.latest?.sheetLines)
    #expect(!output.contains { $0.contains("100 %") || $0.contains(NearFieldMeter.failed) })
    #expect(await core.isWarm == false)
  }

  @Test
  internal func organizationPaceInsideWorkUnlocksCertificateProgress() async throws {
    let reader = Fakes.Reader(idleLifeMs: .max, fieldLifeMs: .max)
    let core = Self.field(reader)
    let result = await core.execute(opening: .organizationCard, operation: .authentication) {
      card, _ in
      CardOperationProgress.observer?(.pace(.confirmation))
      CardOperationProgress.observer?(.certificate(accepted: 1, total: 2))
      guard card.verifyPin1() else { return Fakes.Outcome.refused }
      return card.sign()
    }
    #expect(result == .signed)
    let output = try #require(reader.latest?.sheetLines)
    let half = NearFieldMeter.count(50)
    let complete = NearFieldMeter.count(100)
    #expect(output.contains { $0.hasSuffix(String(localized: "\(half) complete")) })
    #expect(output.last?.hasSuffix(String(localized: "\(complete) complete")) == true)
  }

  @Test
  internal func travelCompletionRequiresTheSameInsertionAndAnActiveRequest() async throws {
    let delivered = OSAllocatedUnfairLock(initialState: [Int]())
    let number = try #require(CardAccessNumber(digits: "123456"))
    let request = TravelDocumentReader.Request(
      access: number, storedAccess: nil, selection: [], expectedCertificate: nil,
      expectedSecurityObject: nil
    ) { event in
      delivered.withLock { $0.append(event.percentage) }
    }
    let capture = TravelDocumentReader.Capture(
      document: TravelDocumentData(
        mrzString: "", parsedMrz: nil, faceImage: nil, signatureImage: nil, dg7Bytes: nil,
        dg11Bytes: nil, dg12Bytes: nil, sodBytes: nil, sodIntegrity: nil, dataGroups: [],
        dg14Bytes: nil, dg15Bytes: nil, chipAuthentication: nil, activeAuthentication: nil),
      terminal: TravelDocumentProgress(accepted: 1, total: 1))
    let selected = DocumentID()
    let source = TravelDocumentReader.ReadSource.readerSlot("Reader", selected)
    #expect(throws: TravelDocumentReader.ReadError.self) {
      _ = try request.accept(capture, source: source, binding: DocumentID())
    }
    #expect(delivered.withLock { $0 }.isEmpty)
    _ = try request.accept(capture, source: source, binding: selected)
    #expect(delivered.withLock { $0 } == [100])
    request.cancelled.withLock { $0 = true }
    #expect(throws: TravelDocumentReader.ReadError.self) {
      _ = try request.accept(capture, source: .nearField, binding: nil)
    }
    #expect(delivered.withLock { $0 } == [100])

    await Task {
      let interrupted = TravelDocumentReader.Request(
        access: number, storedAccess: nil, selection: [], expectedCertificate: nil,
        expectedSecurityObject: nil
      ) { _ in
        withUnsafeCurrentTask { $0?.cancel() }
      }
      #expect(throws: TravelDocumentReader.ReadError.self) {
        _ = try interrupted.accept(capture, source: .nearField, binding: nil)
      }
      #expect(Task.isCancelled)
    }.value
  }
}

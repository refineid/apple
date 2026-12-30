// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  @Suite
  @MainActor
  internal struct RemoteTravelReadsTests {
    @Test
    internal func openingRequestsSelectedFieldsExactlyOnce() throws {
      let reads = RemoteTravelReads()
      let operation = try #require(reads.attempt)
      #if os(iOS)
        #expect(reads.fields == .all)
      #else
        #expect(reads.fields == .details)
      #endif
      #expect(reads.claim(operation))
      #expect(!reads.claim(operation))
      #if os(macOS)
        reads.request(.portrait)
        #expect(reads.attempt == operation)
        #expect(reads.item == nil)
      #endif
      reads.finish(operation, response: nil)
      #expect(reads.failed)
      #expect(reads.attempt == nil)
      #expect(!reads.claim(operation))
    }

    @Test
    internal func cancelOrWithdrawalCannotResendOrAcceptLateResults() throws {
      let reads = RemoteTravelReads()
      let operation = try #require(reads.attempt)
      reads.clear()
      #expect(!reads.claim(operation))

      let reopened = RemoteTravelReads()
      let fresh = try #require(reopened.attempt)
      #expect(!reopened.claim(operation))
      #expect(reopened.claim(fresh))
      reopened.report(42, for: fresh)
      reopened.clear()
      reopened.report(99, for: fresh)
      reopened.finish(fresh, response: try response(for: reopened))
      #if os(macOS)
        reopened.request(.signature)
      #endif
      #expect(reopened.percentage == nil)
      #expect(reopened.result == nil)
      #expect(reopened.attempt == nil)
      #expect(!reopened.claim(fresh))
    }

    #if os(iOS)
      @Test(arguments: [false, true])
      internal func openingReceivesAllAvailableImagesWithoutFollowUp(_ signed: Bool) throws {
        let reads = RemoteTravelReads()
        let initial = try #require(reads.attempt)
        #expect(reads.claim(initial))
        let answer = try response(for: reads, signature: signed ? .available : .unavailable)
        reads.finish(initial, response: answer)
        let result = try #require(reads.result)
        #expect(result.details[.surname] == "EXAMPLE")
        #expect(result.portrait != nil)
        #expect((result.signature != nil) == signed)
        #expect(result.media.pending.isEmpty)
        #expect(reads.attempt == nil)
        #expect(!reads.claim(initial))
        reads.clear()
        #expect(reads.result == nil)
      }
    #else
      @Test
      internal func absentSignatureCannotStartARequest() throws {
        let reads = RemoteTravelReads()
        let initial = try #require(reads.attempt)
        #expect(reads.claim(initial))
        reads.finish(initial, response: try response(for: reads, signature: .unavailable))
        #expect(reads.result?.media.pending == [.portrait])
        reads.request(.signature)
        #expect(reads.attempt == nil && reads.item == nil)
        reads.request(.portrait)
        #expect(reads.attempt != nil && reads.item == .portrait)
      }

      @Test
      internal func imagesRequireAnExplicitRequestAndCancellationPreservesText() throws {
        let reads = RemoteTravelReads()
        let initial = try #require(reads.attempt)
        #expect(reads.claim(initial))
        let text = try response(for: reads)
        reads.finish(initial, response: text)
        #expect(reads.attempt == nil)
        #expect(reads.result?.media.pending == [.portrait, .signature])
        reads.request(.portrait)
        let photo = try #require(reads.attempt)
        #expect(reads.item == .portrait)
        #expect(reads.claim(photo))
        reads.cancel()
        #expect(reads.result?.details == text.details)
        #expect(reads.attempt == nil)
        #expect(!reads.claim(photo))
        reads.request(.signature)
        let mark = try #require(reads.attempt)
        #expect(reads.claim(mark))
        reads.finish(photo, response: nil)
        #expect(reads.item == .signature)
        #expect(!reads.failed)
        reads.finish(mark, response: nil)
        #expect(reads.failed)
        #expect(reads.result?.media.pending == [.portrait, .signature])
        reads.request(.signature)
        let retry = try #require(reads.attempt)
        #expect(retry != mark && reads.claim(retry))
        #expect(!reads.failed)
        reads.clear()
        #expect(reads.result == nil)
        #expect(reads.attempt == nil)
      }
    #endif

    private func response(
      for reads: RemoteTravelReads, signature: RappTravelResult.SignatureAvailability = .available
    ) throws -> RemoteTravelResult {
      let request = try #require(RappTravelRequest(fields: reads.fields))
      let fields: [RappTravelDetail: String] = [
        .surname: "EXAMPLE", .givenNames: "ANNA", .dateOfBirth: "1974-08-12", .sex: "F",
        .nationality: "UTO", .issuingCountry: "UTO", .documentType: "TD3",
        .documentNumber: "L898902C3", .dateOfExpiry: "2012-04-15",
      ]
      #if os(iOS)
        let face = try RemoteTravelResultTests.jpeg(width: 2)
        let mark = signature == .available ? try RemoteTravelResultTests.jpeg(width: 3) : nil
        let response = try #require(
          RappTravelResult(request: request, portrait: face, signature: mark, details: fields))
      #else
        let response = try #require(
          RappTravelResult(
            request: request, portrait: nil, signature: nil,
            signatureAvailability: signature, details: fields))
      #endif
      return try #require(RemoteTravelResult(response))
    }
  }
#endif

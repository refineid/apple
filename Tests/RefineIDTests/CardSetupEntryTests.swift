// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD
  import Foundation
  import Testing

  @testable import CardCore
  @testable import RefineIDTestHost

  /// Setup binds the credential to Settings before any card I/O.
  internal struct CardSetupEntryTests {
    private static let decimalDigits = Array("0123456789")

    private static func digits(count: Int) -> String {
      String(
        String(repeating: "x", count: count).map { _ in
          Self.decimalDigits.randomElement() ?? "0"
        })
    }

    @Test(arguments: [ContactlessCardKind.personal, .organization])
    internal func switchingKindsRejectsAnOpenPrompt(displayed: ContactlessCardKind) throws {
      let digits = Self.digits(count: CardAccessNumber.digitCount)
      let other: ContactlessCardKind = displayed == .personal ? .organization : .personal
      let entry = try #require(CardPriming.SetupEntry(digits: digits, kind: displayed))
      #expect(!entry.matches(other))
      #expect(entry.matches(displayed))
    }

    @Test
    internal func personalEntryCannotBecomePin1() throws {
      let accepted = CardPriming.SetupEntry(
        digits: Self.digits(count: CardAccessNumber.digitCount), kind: .personal)
      let entry = try #require(accepted)
      #expect(entry.kind == .personal)
      #expect(entry.personalAccessNumber() != nil)
      #expect(entry.organizationPin1() == nil)
      #expect(Mirror(reflecting: entry).children.isEmpty)
    }

    @Test
    @MainActor
    internal func passportUsesOnlyAPersonalEntry() throws {
      let digits = Self.digits(count: CardAccessNumber.digitCount)
      let personal = try #require(CardPriming.SetupEntry(digits: digits, kind: .personal))
      let organization = try #require(CardPriming.SetupEntry(digits: digits, kind: .organization))
      let passport = CardAnswers.passport
      let office = CardAnswers.idMe
      let citizen = CardAnswers.thalesV50
      #expect(personal.target(answerToReset: passport) == .passport)
      #expect(organization.target(answerToReset: passport) == .incompatible)
      #expect(personal.target(answerToReset: office) == .incompatible)
      #expect(organization.target(answerToReset: office) == .identity)
      #expect(personal.target(answerToReset: citizen) == .identity)
      let unknown = WireHex.data("3B00")
      for entry in [personal, organization] {
        #expect(entry.target(answerToReset: Data()) == .identity)
        #expect(entry.target(answerToReset: unknown) == .identity)
        #expect(entry.target(answerToReset: Data([0])) == .incompatible)
        #expect(entry.target(answerToReset: CardAnswers.oberthurAsPrinted) == .incompatible)
        #expect(entry.target(answerToReset: passport.dropLast()) == .incompatible)
      }
      #expect(personal.target(answerToReset: CardAnswers.idMeContactless) == .incompatible)
    }

    #if os(iOS)
      @Test
      @MainActor
      internal func leavingSetupCancelsAndDiscardsALateFailure() async throws {
        let model = TravelDocumentModel()
        let number = try #require(
          CardAccessNumber(digits: Self.digits(count: CardAccessNumber.digitCount)))
        let request = TravelDocumentReader.Request(
          access: number, storedAccess: nil, selection: [], expectedCertificate: nil,
          expectedSecurityObject: nil, progress: { _ in Issue.record("Late progress") })
        let token = WebEidCancellation()
        do {
          _ = try await WebEidCancellation.$acquisition.withValue(token) {
            try await model.duringBoundRead(lifetime: model.lifetime, request: request) {
              await Task.yield()
              model.clearAll()
              #expect(token.isCancelled)
              #expect(request.cancelled.withLock { $0 })
              throw TravelDocumentReader.ReadError.accessKeyRejected
            }
          }
          Issue.record("An interrupted read completed")
        } catch {
          #expect(error is CancellationError)
        }
      }

      @Test
      @MainActor
      internal func leavingDuringFeedbackSuppressesPassportCorrection() {
        let model = TravelDocumentModel()
        let lifetime = model.lifetime
        func refusal() -> CardSetupRefusal? {
          CardPrimingModel.passportFailure(.accessKeyRejected, lifetime: lifetime, in: model)?
            .refusal
        }
        #expect(refusal() == .wrongCardAccessNumber)
        model.clearAll()
        #expect(refusal() == nil)
      }

      @Test
      @MainActor
      internal func passportDetailsRemainLocalUntilDismissal() throws {
        let digits = Self.digits(count: CardAccessNumber.digitCount)
        let number = try #require(CardAccessNumber(digits: digits))
        let data = TravelDocumentData(
          mrzString: "", parsedMrz: nil, faceImage: nil, signatureImage: nil, dg7Bytes: nil,
          dg11Bytes: nil, dg12Bytes: nil, sodBytes: Data([1]), sodIntegrity: nil,
          dataGroups: [.dg1, .dg2, .dg7], dg14Bytes: nil, dg15Bytes: nil,
          chipAuthentication: nil, activeAuthentication: nil)
        let result = TravelDocumentReader.ReadResult(
          document: data, source: .nearField, storedAccess: nil)
        let model = TravelDocumentModel(expectedCertificate: nil, registry: DocumentRegistry())
        model.registry.replace([])
        let lifetime = model.lifetime
        let first = try #require(DocumentRegistry.Antenna(in: model.registry))
        model.registry.routeMonitor.interrupt()
        model.registry.routeMonitor.beginScan()
        model.registry.replace([])
        func present(_ selection: DocumentRegistry.Antenna) -> Bool {
          model.presentPassport(result, access: number, lifetime: lifetime, antenna: selection)
        }
        #expect(!present(first))
        let second = try #require(DocumentRegistry.Antenna(in: model.registry))
        #expect(present(second))
        #expect(model.hasAttemptedAutoRead)
        #expect(model.media.pending == [.portrait, .signature])
        #expect(model.media.loaded.isEmpty)
        #expect(model.state(for: nil).access != nil)
        model.clearAll()
        #expect(model.state(for: nil).access == nil)
        #expect(!present(second))
        #expect(model.document == nil)
      }
    #endif

    @Test
    internal func organizationEntryCannotBecomeCan() throws {
      let accepted = CardPriming.SetupEntry(
        digits: Self.digits(count: CardAccessNumber.digitCount), kind: .organization)
      let entry = try #require(accepted)
      #expect(entry.kind == .organization)
      #expect(entry.personalAccessNumber() == nil)
      #expect(entry.organizationPin1() != nil)
      #expect(Mirror(reflecting: entry).children.isEmpty)
    }

    @Test
    internal func personalModeRejectsOrganizationOnlyEntries() {
      for count in [Pin1.minimumDigitCount, Pin1.maximumDigitCount] {
        let accepted = CardPriming.SetupEntry(digits: Self.digits(count: count), kind: .personal)
        #expect(accepted == nil)
      }
    }

    @Test
    internal func organizationModeAcceptsItsCredentialBounds() {
      for count in [Pin1.minimumDigitCount, Pin1.maximumDigitCount] {
        let accepted = CardPriming.SetupEntry(
          digits: Self.digits(count: count), kind: .organization)
        #expect(accepted != nil)
      }
    }

    @Test(arguments: [ContactlessCardKind.personal, .organization])
    internal func invalidEntryIsRefused(kind: ContactlessCardKind) {
      let accepted = CardPriming.SetupEntry(digits: "not a credential", kind: kind)
      #expect(accepted == nil)
    }
  }
#endif

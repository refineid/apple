// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import CardCore
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  internal struct DebugPaceCardTests {
    private static let citizen = CardAnswers.thalesV51Contactless

    private static func match(
      _ numbering: CredentialReferenceSet?, marked: Bool
    ) throws -> PrimeStore.ContactlessMatch {
      let synthetic = String(repeating: "0", count: CardAccessNumber.digitCount)
      let chip = try #require(ChipSerial(value: "fixture"))
      let identity = try #require(
        PrimedIdentity(
          can: synthetic, certificate: Data("fixture".utf8), issuer: nil, chipSerial: chip,
          activationCheck: .passed, cardNumbering: numbering))
      return PrimeStore.ContactlessMatch(identity: identity, isRegistrationField: marked)
    }

    @Test("The personal timing probe requires a recognized contactless citizen card")
    internal func family() {
      let rejected = [
        CardAnswers.idMeContactless, CardAnswers.cosmoXContactless, CardAnswers.passport,
        CardAnswers.thalesV51, CardAnswers.malformedCosmoX, Data(), Data("unknown".utf8),
      ]
      for atr in rejected {
        #expect(DebugPaceCard(answerToReset: atr) == nil)
      }
      #expect(DebugPaceCard(answerToReset: Self.citizen) != nil)
    }

    @Test("Only the selected personal registration for this field can supply a number")
    internal func registration() throws {
      let card = try #require(DebugPaceCard(answerToReset: Self.citizen))
      let expected = try #require(PrimeLookupIdentifier(answerToReset: Self.citizen))
      let read = { Self.citizen }
      for field in [DebugPaceCard.Field.attachedReader, .phone] {
        let marked = field == .phone
        for numbering in [
          CredentialReferenceSet.citizen, .organization, .estonian2018, .estonian2025, nil,
        ] {
          let match = try Self.match(numbering, marked: marked)
          let allowed =
            card.selectedNumber(in: field, currentAnswer: read) { lookup in
              #expect(lookup == expected)
              return match
            } != nil
          #expect(allowed == (numbering == .citizen))
        }
        let other = try Self.match(.citizen, marked: !marked)
        #expect(
          card.selectedNumber(in: field, currentAnswer: read, selected: { _ in other }) == nil)
        #expect(card.selectedNumber(in: field, currentAnswer: read, selected: { _ in nil }) == nil)
      }
    }

    @Test("Discovery retains the original handle even when another card has the same ATR")
    internal func sameFamilyReplacement() throws {
      let old = UUID()
      var available = old
      let observe = { (_: String) in available }
      let live = { (handle: UUID) in handle == available ? Self.citizen : nil }
      let compacted = DebugPaceCard.attached(
        names: ["Reader", "Reader", CardTransport.nearFieldSlotMarker],
        marked: { false }, capture: observe, liveAnswer: live)
      let found = try #require(compacted)
      #expect(found.handle == old)
      available = UUID()
      #expect(live(available) == Self.citizen)
      #expect(!found.card.canReadAttachedCard(marked: false, liveAnswer: live(found.handle)))
      #expect(!found.card.canReadAttachedCard(marked: true, liveAnswer: live(available)))
      let replaced = DebugPaceCard.attached(
        names: ["Reader"],
        marked: {
          if available == old { available = UUID() }
          return false
        },
        capture: { _ in
          available = old
          return old
        }, liveAnswer: live)
      #expect(replaced == nil)
    }

    @Test("The reader probe does not take a marked hold, phone antenna or ambiguous inventory")
    internal func readerOwnership() {
      let unexpected = { (_: String) -> Data? in
        Issue.record("Tried to take a reserved field")
        return nil
      }
      let busy = DebugPaceCard.attached(
        names: ["Reader"], marked: { true }, capture: unexpected, liveAnswer: { $0 })
      #expect(busy == nil)
      let phone = DebugPaceCard.attached(
        names: [CardTransport.nearFieldSlotMarker], marked: { false }, capture: unexpected,
        liveAnswer: { $0 })
      #expect(phone == nil)
      let two = DebugPaceCard.attached(
        names: ["First", "Second"], marked: { false }, capture: { _ in Self.citizen },
        liveAnswer: { $0 })
      #expect(two == nil)
    }

    @Test("Both outcomes report timing without the underlying error")
    internal func timings() throws {
      // EF.CardAccess with a single generic brainpoolP384r1 suite,
      // BSI TR-03110-3 section A.1.1.1 and table 4.
      let fixture = WireHex.data("31143012060A04007F00070202040204020102020110")
      let suite = try #require(try CardAccess.parse(fixture).genericMappingSuite)
      var attempts = 0
      let success = DebugPaceCard.measure(suite: suite) { attempts += 1 }
      let failure = DebugPaceCard.measure(suite: suite) { throw CancellationError() }
      #expect(attempts == 1)
      #expect(success.succeeded && !failure.succeeded)
      let passed = try #require(success.lines.first)
      let rejected = try #require(failure.lines.first)
      #expect(passed.hasPrefix("PACE \(suite.summary) completed in "))
      #expect(rejected.hasPrefix("PACE \(suite.summary) failed after "))
      #expect(passed.hasSuffix(" ms") && rejected.hasSuffix(" ms"))
      #expect(!rejected.contains("CancellationError"))
    }

    @Test("A removed or replaced card revokes permission while selection is read")
    internal func revoked() throws {
      let card = try #require(DebugPaceCard(answerToReset: Self.citizen))
      let match = try Self.match(.citizen, marked: true)
      for stale in [CardAnswers.passport, nil] {
        var current: Data? = Self.citizen
        let answer = { current }
        let attempted =
          card.selectedNumber(in: .phone, currentAnswer: answer) { _ in
            current = stale
            return match
          } != nil
        #expect(!attempted)
        let second = card.selectedNumber(in: .phone, currentAnswer: answer) { _ in
          Issue.record("A stale probe consulted protected storage")
          return match
        }
        #expect(second == nil)
      }
    }
  }
#endif

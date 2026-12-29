// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  @testable import CardCore
  import Foundation
  import RappEngine
  import Testing

  @Suite
  internal struct TravelBindingTests {
    @Test
    internal func standalonePassportRequiresNoLogin() throws {
      var state = RappHeldRequesterSession.State()
      let available = RappCardStatus(
        card: .absent, reader: .absent, signing: .unavailable, travel: true)
      state.observe(available)
      let initial = try #require(state.travelOffers.binding(for: nil))
      #expect(state.cardBinding == nil)
      #expect(state.signingBinding == nil)
      state.observe(available)
      #expect(state.travelOffers.binding(for: nil) == initial)
      state.observe(RappCardStatus(card: .absent, reader: .absent, signing: .unavailable))
      #expect(state.travelOffers.binding(for: nil) == nil)
      state.observe(available)
      #expect(state.travelOffers.binding(for: nil) != initial)
    }

    @Test
    internal func onlyTheSelectedCapabilityControlsItsGeneration() throws {
      var state = RappHeldRequesterSession.State()
      let leaf = try #require(RappCertificateFingerprint(certificate: Data("first".utf8)))
      let other = try #require(RappCertificateFingerprint(certificate: Data("second".utf8)))
      let both = RappCardStatus(
        card: .present(leaf), reader: .absent, signing: .unavailable,
        travel: true, cardTravel: true)
      state.observe(both)
      let bound = try #require(state.travelOffers.binding(for: leaf))
      let standalone = try #require(state.travelOffers.binding(for: nil))
      #expect(bound != standalone)
      #expect(state.travelOffers.binding(for: other) == nil)
      state.observe(
        RappCardStatus(card: .present(leaf), reader: .absent, signing: .available, cardTravel: true)
      )
      #expect(state.travelOffers.binding(for: leaf) == bound)
      #expect(state.travelOffers.binding(for: nil) == nil)
      state.observe(both)
      let newScanner = try #require(state.travelOffers.binding(for: nil))
      #expect(newScanner != standalone)
      state.observe(
        RappCardStatus(card: .present(leaf), reader: .absent, signing: .available, travel: true))
      #expect(state.travelOffers.binding(for: leaf) == nil)
      #expect(state.travelOffers.binding(for: nil) == newScanner)
      state.observe(both)
      #expect(state.travelOffers.binding(for: leaf) != bound)
      #expect(state.travelOffers.binding(for: nil) == newScanner)
    }

    @Test
    internal func retapCannotRestoreAnOldBindingAndDoesNotWithdrawStandalone() throws {
      var state = RappHeldRequesterSession.State()
      let leaf = try #require(RappCertificateFingerprint(certificate: Data("first".utf8)))
      let offer = RappCardStatus(
        card: .present(leaf), reader: .attached, signing: .unavailable,
        travel: true, cardTravel: true)
      state.observe(offer)
      let initial = try #require(state.travelOffers.binding(for: leaf))
      let standalone = try #require(state.travelOffers.binding(for: nil))
      state.observe(
        RappCardStatus(card: .absent, reader: .attached, signing: .unavailable, travel: true))
      #expect(state.travelOffers.binding(for: leaf) == nil)
      #expect(state.travelOffers.binding(for: nil) == standalone)
      state.observe(offer)
      #expect(state.travelOffers.binding(for: leaf) != initial)
      #expect(state.travelOffers.binding(for: nil) == standalone)
    }
  }
#endif

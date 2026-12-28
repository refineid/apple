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
      let initial = try #require(state.travelBinding)
      #expect(state.cardBinding == nil)
      #expect(state.signingBinding == nil)
      let request = try #require(RappTravelRequest(fields: .all))
      #expect(initial.permits(request))
      state.observe(available)
      #expect(state.travelBinding == initial)
      state.observe(RappCardStatus(card: .absent, reader: .absent, signing: .unavailable))
      #expect(state.travelBinding == nil)
      state.observe(available)
      #expect(state.travelBinding != initial)
    }

    @Test
    internal func sameLeafAfterRetapCannotReuseScannerGeneration() throws {
      var state = RappHeldRequesterSession.State()
      let leaf = try #require(RappCertificateFingerprint(certificate: Data("first".utf8)))
      let other = try #require(RappCertificateFingerprint(certificate: Data("second".utf8)))
      let offer = RappCardStatus(
        card: .present(leaf), reader: .attached, signing: .unavailable, travel: true)
      state.observe(offer)
      let initial = try #require(state.travelBinding)
      let matching = try #require(RappTravelRequest(fields: .images, certificate: leaf))
      let wrong = try #require(RappTravelRequest(fields: .images, certificate: other))
      #expect(initial.permits(matching))
      #expect(!initial.permits(wrong))
      state.observe(
        RappCardStatus(card: .absent, reader: .attached, signing: .unavailable, travel: true))
      let standalone = try #require(state.travelBinding)
      #expect(!standalone.permits(matching))
      state.observe(offer)
      #expect(state.travelBinding != initial)
      #expect(state.travelBinding != standalone)
    }
  }
#endif

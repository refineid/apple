// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

extension DocumentRegistryTests {
  @Test
  internal func duplicateSigningLeafPreservesTheAuthenticationOffer() throws {
    let der = try MockCardCertificate.makeCertificate()
    let document = try #require(
      DocumentRegistry.ServedDocument(authentication: der, signing: der, check: .eligible))
    #expect(document.certificates.auth?.leafDER == der)
    #expect(document.certificates.signing.isEmpty)
  }

  @Test
  internal func servedLeavesBelongToOneInsertion() throws {
    let registry = DocumentRegistry()
    let card = Self.antenna("Contact")
    registry.replace([card])
    let route = registry.sessionRoute
    let owner = try #require(registry.soleReader)
    let der = try MockCardCertificate.makeCertificate()
    let document = try #require(
      DocumentRegistry.ServedDocument(authentication: der, signing: nil, check: .initialPin2))
    func selected(_ request: CardSessionRoute) -> DocumentRegistry.ServedDocument? {
      registry.servedDocument(on: request) {
        Issue.record("A reader cannot use the antenna's saved identity")
        return document
      }
    }
    #expect(selected(route) == nil)
    registry.remember(document, for: owner)
    registry.replace([card])
    #expect(selected(route)?.certificates.auth?.leafDER == der)
    #expect(selected(route)?.certificates.signing.isEmpty == true)
    #expect(selected(route)?.signingCheck == .initialPin2)

    registry.replace([])
    registry.replace([Self.antenna(card.slotName)])
    registry.remember(document, for: owner)
    #expect(selected(route) == nil)
    #expect(selected(registry.sessionRoute) == nil)
  }

  @Test
  internal func antennaLookupTracksLockSelectionAndInterruption() throws {
    let registry = DocumentRegistry()
    registry.replace([])
    let route = registry.sessionRoute
    let der = try MockCardCertificate.makeCertificate()
    let document = try #require(
      DocumentRegistry.ServedDocument(authentication: der, signing: nil, check: .unavailable))
    let selected = registry.servedDocument(on: route, antenna: { document })
    #expect(selected?.certificates.auth?.leafDER == der)
    #expect(registry.servedDocument(on: route, antenna: { nil }) == nil)
    let interrupted = registry.servedDocument(on: route) {
      registry.routeMonitor.interrupt()
      return document
    }
    #expect(interrupted == nil)
    registry.routeMonitor.beginScan()
    registry.replace([])
    #expect(registry.servedDocument(on: route, antenna: { document }) == nil)
  }
}

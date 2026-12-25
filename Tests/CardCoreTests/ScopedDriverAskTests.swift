// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Testing

@testable import CardCore

@Suite
internal struct ScopedDriverAskTests {
  @Test
  internal func activationIsVisibleOnlyToLifecycleObservers() {
    let tokenID =
      CardTokenNamespace.tokenPrefix + ActivationTokenIdentity.instanceID(forSlotNamed: "Contact")
    #expect(CardTokenNamespace.isLocalCardToken(tokenIdentifier: tokenID))
    #expect(!CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: tokenID))
  }

  @Test(arguments: [CardDriverAsk.cardAccessNumber, .refusedAccessNumber, .cardSlot])
  internal func eventsNeverPublishKeysOrReuseAnInsertion(_ ask: CardDriverAsk) {
    let slot = "Antenna"
    let event = ScopedDriverAsk(slotName: slot, ask: ask)
    let tokenID = CardTokenNamespace.tokenPrefix + event.instanceID
    #expect(ScopedDriverAsk(tokenID: tokenID, slotName: slot) == event)
    #expect(ScopedDriverAsk(tokenID: tokenID, slotName: nil) == nil)
    #expect(ScopedDriverAsk(tokenID: event.instanceID, slotName: slot) == nil)
    #expect(ScopedDriverAsk(tokenID: tokenID + "x", slotName: slot) == nil)
    #expect(!CardTokenNamespace.isLocalCardToken(tokenIdentifier: tokenID))
    #expect(!CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: tokenID))
    #expect(!CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: tokenID + "x"))
    #expect(
      !CardTokenNamespace.isPublishedCardIdentity(
        tokenIdentifier: "fi.refineid.ReFineID.ctk:" + event.instanceID))
    #expect(ScopedDriverAsk(slotName: slot, ask: ask) != event)
  }
}

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Testing

@testable import CardCore

internal struct ActivationTokenIdentityTests {
  @Test
  internal func everyMintIsDistinctAndRestrictedToTheDriver() {
    let instance = ActivationTokenIdentity.instanceID()
    let token = CardTokenNamespace.tokenPrefix + instance
    #expect(instance != ActivationTokenIdentity.instanceID())
    #expect(ActivationTokenIdentity.isEvent(tokenID: token))
    #expect(!ActivationTokenIdentity.isEvent(tokenID: "other:" + instance))
    #expect(!ActivationTokenIdentity.isEvent(tokenID: token + "-extra"))
    #expect(!CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: token))
  }

  @Test
  internal func malformedActivationTokensCannotBecomeIdentities() {
    let token = CardTokenNamespace.tokenPrefix + ActivationTokenIdentity.instancePrefix + "bad"
    #expect(!ActivationTokenIdentity.isEvent(tokenID: token))
    #expect(!CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: token))
  }
}

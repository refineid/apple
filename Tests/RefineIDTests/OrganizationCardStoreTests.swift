// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

/// The organization-card switch reads off unless the Settings app
/// stored on.
///
/// Serialized: the tests share one isolated domain and take turns.
@MainActor
@Suite(.serialized)
internal struct OrganizationCardStoreTests {
  private static let deliveryTimeout: Duration = .seconds(2)
  private static let deliveryInterval: Duration = .milliseconds(10)

  /// Whether this test build was compiled with the gate on.
  private static var compiledWithOrganizationSupport: Bool {
    #if FEATURE_ORGANIZATION_CARD
      true
    #else
      false
    #endif
  }

  /// An isolated domain; the tests never touch the shared defaults.
  private static func freshDefaults() throws -> UserDefaults {
    let name = "OrganizationCardStoreTests"
    let defaults = try #require(UserDefaults(suiteName: name))
    defaults.removePersistentDomain(forName: name)
    return defaults
  }

  /// Nothing stored means a personal card.
  @Test
  internal func unsetLoadsOff() throws {
    #expect(!OrganizationCardStore.load(from: try Self.freshDefaults()))
  }

  /// A stored switch is what loads.
  @Test(arguments: [true, false])
  internal func storedSwitchLoadsBack(enabled: Bool) throws {
    let defaults = try Self.freshDefaults()
    defaults.set(enabled, forKey: OrganizationCardStore.key)
    #expect(OrganizationCardStore.load(from: defaults) == enabled)
  }

  /// A supporting build follows the stored switch.
  @Test(arguments: [true, false])
  internal func supportedKindFollowsTheSwitch(enabled: Bool) throws {
    let defaults = try Self.freshDefaults()
    defaults.set(enabled, forKey: OrganizationCardStore.key)
    #expect(
      OrganizationCardStore.kind(from: defaults, organizationSupported: true)
        == (enabled ? .organization : .personal))
  }

  /// A stale on-switch never yields an organization kind in a build
  /// without support, and gating leaves the stored value intact.
  @Test
  internal func staleSwitchIsGatedAndPreserved() throws {
    let defaults = try Self.freshDefaults()
    defaults.set(true, forKey: OrganizationCardStore.key)
    #expect(
      OrganizationCardStore.kind(from: defaults, organizationSupported: false) == .personal)
    #expect(OrganizationCardStore.load(from: defaults))
  }

  /// Settings can finish writing after the scene became active.
  @Test
  internal func openPromptFollowsLateSettingsChangesInBothDirections() async throws {
    let defaults = try Self.freshDefaults()
    let selection = OrganizationCardStore.Selection(defaults: defaults, organizationSupported: true)
    selection.refresh()
    #expect(selection.kind == .personal)
    for expected in [ContactlessCardKind.organization, .personal, .organization] {
      defaults.set(expected == .organization, forKey: OrganizationCardStore.key)
      let deadline = ContinuousClock.now + Self.deliveryTimeout
      while selection.kind != expected, ContinuousClock.now < deadline {
        try await Task.sleep(for: Self.deliveryInterval)
      }
      try #require(selection.kind == expected)
    }
  }

  @Test
  internal func foregroundRefreshReadsTheLatestPreferenceAndRespectsSupport() throws {
    let defaults = try Self.freshDefaults()
    defaults.set(true, forKey: OrganizationCardStore.key)
    let selection = OrganizationCardStore.Selection(defaults: defaults, organizationSupported: true)
    let gated = OrganizationCardStore.Selection(defaults: defaults, organizationSupported: false)
    #expect(selection.kind == .organization)
    #expect(gated.kind == .personal)
    defaults.removeObject(forKey: OrganizationCardStore.key)
    selection.refresh()
    #expect(selection.kind == .personal)
    defaults.set(true, forKey: OrganizationCardStore.key)
    selection.refresh()
    gated.refresh()
    #expect(selection.kind == .organization)
    #expect(gated.kind == .personal)
    #expect(OrganizationCardStore.load(from: defaults))
  }

  /// The build under test follows its own feature gate.
  @Test
  internal func buildUnderTestMatchesItsGate() throws {
    #expect(OrganizationCardSupport.isEnabled == Self.compiledWithOrganizationSupport)
    let defaults = try Self.freshDefaults()
    defaults.set(true, forKey: OrganizationCardStore.key)
    #expect(
      OrganizationCardStore.kind(from: defaults)
        == (Self.compiledWithOrganizationSupport ? .organization : .personal))
  }

}

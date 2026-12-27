// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Combine
import Foundation

/// The card kind selected for the phone's NFC antenna.
///
/// Off means a personal card: the prompt takes exactly the six printed
/// digits and starts its hold on the sixth. On means an organization
/// card: the prompt takes its PIN 1 of four to twelve digits instead.
/// The setting selects the credential and identity; card failures never
/// select the other kind. Written by Settings; nothing stored means off.
///
/// A build without organization-card support
/// (``OrganizationCardSupport``) never resolves the stored switch to
/// an organization kind; the stored value itself is left as it is, so
/// a later supporting build finds the holder's choice intact.
internal enum OrganizationCardStore: Sendable {
  /// One live selection for the setup screen and its open credential prompt.
  ///
  /// Settings can deliver a preference change after the app becomes active.
  /// Observe the key across processes. A queued notification always reads the
  /// current preference so an older delivery cannot restore the previous mode.
  @MainActor
  internal final class Selection: ObservableObject {
    @Published internal private(set) var kind: ContactlessCardKind

    private let defaults: UserDefaults
    private let organizationSupported: Bool
    private var observation: NSKeyValueObservation?

    internal init(
      defaults: UserDefaults,
      organizationSupported: Bool
    ) {
      self.defaults = defaults
      self.organizationSupported = organizationSupported
      kind = OrganizationCardStore.kind(
        from: defaults, organizationSupported: organizationSupported)
      observation = defaults.observe(\.organizationCardEnabled, options: [.initial, .new]) {
        [weak self] _, _ in
        Task { @MainActor in self?.refresh() }
      }
    }

    internal func refresh() {
      let selected = OrganizationCardStore.kind(
        from: defaults, organizationSupported: organizationSupported)
      guard selected != kind else { return }
      kind = selected
    }
  }

  /// The preferences key holding the switch.
  internal static let key = #keyPath(UserDefaults.organizationCardEnabled)

  /// The kind used for NFC setup, operations and stored identity selection.
  internal static func kind(from defaults: UserDefaults) -> ContactlessCardKind {
    kind(from: defaults, organizationSupported: OrganizationCardSupport.isEnabled)
  }

  /// The kind for `defaults` under an explicit support answer.
  internal static func kind(
    from defaults: UserDefaults,
    organizationSupported: Bool
  ) -> ContactlessCardKind {
    (load(from: defaults) ? ContactlessCardKind.organization : .personal)
      .gated(organizationSupported: organizationSupported)
  }

  internal static func kind() -> ContactlessCardKind {
    kind(from: .standard)
  }

  /// Publishes the setting to the token extension before NFC can open.
  internal static func synchronize() {
    ContactlessCardKindStore.save(kind())
  }

  /// The switch as stored, or off when nothing is stored.
  internal static func load(from defaults: UserDefaults) -> Bool {
    defaults.bool(forKey: Self.key)
  }
}

extension UserDefaults {
  /// Settings writes this key from another process.
  @objc fileprivate dynamic var organizationCardEnabled: Bool {
    bool(forKey: OrganizationCardStore.key)
  }
}

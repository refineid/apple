// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if !os(macOS) || FEATURE_TIMESTAMP_CONFIG

  import Foundation
  import Testing

  @testable import RefineIDTestHost

  /// Validation of Settings-written timestamp authority URLs (#450).
  @Suite
  internal struct TimestampAuthorityValidationTests {
    private static func freshDefaults() throws -> UserDefaults {
      let suiteName = "fi.refineid.tests.timestamp-validation.\(UUID().uuidString)"
      let defaults = try #require(UserDefaults(suiteName: suiteName))
      defaults.removePersistentDomain(forName: suiteName)
      return defaults
    }

    /// A Settings-written custom authority is kept only after a probe returns a
    /// verified token; a failing probe reverts to the previously proven address
    /// (or shipped default) so signing never steers to an unproven URL.
    @Test
    internal func validateConfiguredAcceptsProvenAddressAndRevertsUnproven() async throws {
      let defaults = try Self.freshDefaults()
      let proven = "https://proven.example.com/tsa"
      let unproven = "https://unproven.example.com/tsa"
      let now = Date()

      defaults.set(proven, forKey: TimestampAuthorityStore.key)
      let accepted = await TimestampAuthorityStore.validateConfigured(
        in: defaults,
        now: now,
        probe: { address in
          #expect(address == proven)
        }
      )
      #expect(accepted)
      #expect(TimestampAuthorityStore.load(from: defaults) == proven)
      #expect(TimestampAuthorityStore.verification(for: proven, in: defaults)?.succeeded == true)

      defaults.set(unproven, forKey: TimestampAuthorityStore.key)
      let rejected = await TimestampAuthorityStore.validateConfigured(
        in: defaults,
        now: now,
        probe: { _ in
          throw TimestampClient.Failure.untrustedAuthority
        }
      )
      #expect(!rejected)
      #expect(TimestampAuthorityStore.load(from: defaults) == proven)
      #expect(
        TimestampAuthorityStore.verification(for: unproven, in: defaults)?.succeeded == false)

      let freshDefaults = try Self.freshDefaults()
      freshDefaults.set(unproven, forKey: TimestampAuthorityStore.key)
      let rejectedFresh = await TimestampAuthorityStore.validateConfigured(
        in: freshDefaults,
        now: now,
        probe: { _ in
          throw TimestampClient.Failure.authorityDeclined
        }
      )
      #expect(!rejectedFresh)
      #expect(
        TimestampAuthorityStore.load(from: freshDefaults)
          == TimestampAuthorityStore.defaultAuthority)
    }
  }

#endif

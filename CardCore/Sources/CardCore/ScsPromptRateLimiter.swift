// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import os

/// Per-origin sliding-window rate limiter and post-refusal cooldown
/// guarding the SCS PIN prompt against prompt-fatigue loops.
public final class ScsPromptRateLimiter: Sendable {
  /// Whether a new PIN prompt may be shown for an origin at `now`.
  public enum Decision: Equatable, Sendable {
    /// The prompt may proceed and has been counted against the window.
    case allow

    /// The prompt is suppressed with a policy reason.
    case throttled(String)
  }

  private struct Bucket {
    var timestamps: [Date]
    var cooldownUntil: Date?
  }

  private enum Key: Hashable, Sendable {
    case absent
    case site(ScsWebOrigin.Site)

    init?(_ origin: String?) {
      guard let origin else {
        self = .absent
        return
      }
      guard let validated = try? ScsWebOrigin(origin) else { return nil }
      self = .site(validated.site)
    }
  }

  private struct State {
    var sites: [Key: Bucket] = [:]
    var admissionAfter: Date?
  }

  private let windowSeconds: Double
  private let maximumPerWindow: Int
  private let refusalCooldownSeconds: Double
  private let buckets = OSAllocatedUnfairLock(initialState: State())

  /// Creates a rate limiter with explicit window and cooldown bounds.
  public init(
    windowSeconds: Double,
    maximumPerWindow: Int,
    refusalCooldownSeconds: Double
  ) {
    self.windowSeconds = windowSeconds
    self.maximumPerWindow = maximumPerWindow
    self.refusalCooldownSeconds = refusalCooldownSeconds
  }

  /// Creates a rate limiter using the standard SCS prompt policy.
  public convenience init() {
    self.init(
      windowSeconds: ScsValues.promptWindowSeconds,
      maximumPerWindow: ScsValues.promptMaximumPerWindow,
      refusalCooldownSeconds: ScsValues.promptRefusalCooldownSeconds
    )
  }

  /// Evaluates `origin` at `now` and records the prompt when allowed.
  public func checkAndRecordPrompt(origin: String?, at now: Date) -> Decision {
    guard let key = Key(origin) else { return .throttled("invalid signing origin") }
    return buckets.withLock { state in
      prune(state: &state.sites, now: now)
      guard
        state.sites[key] != nil
          || (state.sites.count < ScsValues.promptMaxTrackedOrigins
            && (state.admissionAfter.map { now >= $0 } ?? true))
      else {
        return .throttled("too many active signing origins; wait before retrying")
      }
      var bucket = state.sites[key] ?? Bucket(timestamps: [], cooldownUntil: nil)
      if let cooldownUntil = bucket.cooldownUntil, now < cooldownUntil {
        return .throttled("signature prompt is cooling down after a cancelled or refused PIN")
      }
      guard bucket.timestamps.count < maximumPerWindow else {
        return .throttled("too many signature prompts from this origin; wait before retrying")
      }
      bucket.timestamps.append(now)
      bucket.cooldownUntil = nil
      state.sites[key] = bucket
      return .allow
    }
  }

  /// Imposes the post-refusal cooldown on `origin` after a cancelled or
  /// rejected PIN entry.
  public func recordRefusal(origin: String?, at now: Date) {
    guard let key = Key(origin) else { return }
    let until = now.addingTimeInterval(refusalCooldownSeconds)
    buckets.withLock { state in
      prune(state: &state.sites, now: now)
      var bucket = state.sites[key] ?? Bucket(timestamps: [], cooldownUntil: nil)
      // A prompt can outlive its own window. If every slot is now in
      // use, defer new admissions through the outstanding cooldown.
      guard state.sites[key] != nil || state.sites.count < ScsValues.promptMaxTrackedOrigins else {
        state.admissionAfter = max(state.admissionAfter ?? until, until)
        return
      }
      bucket.cooldownUntil = until
      state.sites[key] = bucket
    }
  }

  /// Clears all recorded prompt history and cooldowns.
  public func reset() {
    buckets.withLock { state in
      state = State()
    }
  }

  private func prune(state: inout [Key: Bucket], now: Date) {
    let cutoff = now.addingTimeInterval(-windowSeconds)
    for (key, var bucket) in state {
      bucket.timestamps.removeAll { timestamp in timestamp <= cutoff }
      let cooledDown = bucket.cooldownUntil.map { now >= $0 } ?? true
      if bucket.timestamps.isEmpty, cooledDown {
        state.removeValue(forKey: key)
      } else {
        state[key] = bucket
      }
    }
  }
}

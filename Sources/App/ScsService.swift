// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_SCS
  import CardCore
  import SwiftUI

  /// Starts the local signing server only for the holder's stored
  /// opt-in, removes the localhost identity and trust on opt-out, and
  /// publishes listener errors, pending prompt status, and holder-only
  /// PIN notices.
  @MainActor
  internal final class ScsService: ObservableObject {
    /// One server per attempt so a delayed callback cannot cross an opt-out or retry.
    @MainActor
    private final class Listener {
      private var server: ScsServer?
      private var active: UUID?

      fileprivate func start() {
        let run = UUID()
        active = run
        let listener = ScsServer { [weak self] error in
          Task { @MainActor in
            guard self?.active == run else { return }
            ScsService.shared.setStatusError(error)
          }
        }
        server = listener
        listener.start()
      }

      fileprivate func stop() {
        active = nil
        server?.stop()
        server = nil
      }
    }

    internal static let shared = ScsService()

    @Published internal private(set) var isEnabled: Bool
    @Published internal private(set) var statusError: String?
    @Published internal private(set) var pendingRequestOrigin: String?
    @Published internal private(set) var holderNotice: String?

    private let controller: ScsOptInController

    private convenience init() {
      let listener = Listener()
      self.init(
        defaults: .standard,
        start: { listener.start() },
        stop: { listener.stop() },
        removeIdentity: { ScsIdentityStore.removeAll() }
      )
    }

    internal init(
      defaults: UserDefaults,
      start: @escaping () -> Void,
      stop: @escaping () -> Void,
      removeIdentity: @escaping () -> Void
    ) {
      let optIn = ScsOptInController(
        defaults: defaults,
        start: start,
        stop: stop,
        removeIdentity: removeIdentity
      )
      self.controller = optIn
      self.isEnabled = optIn.isEnabled
    }

    /// Restores an explicit opt-in without creating an identity when
    /// disabled.
    internal func restore() {
      statusError = nil
      controller.restore()
      isEnabled = controller.isEnabled
    }

    internal func setEnabled(_ enabled: Bool) {
      statusError = nil
      controller.setEnabled(enabled)
      isEnabled = controller.isEnabled
      if !enabled {
        pendingRequestOrigin = nil
        holderNotice = nil
      }
    }

    internal func setStatusError(_ error: String?) {
      guard isEnabled else { return }
      if error != nil { controller.listenerFailed() }
      statusError = error
    }

    internal func setPendingRequest(origin: String?) {
      pendingRequestOrigin =
        ScsOriginPolicy.sanitizedForDisplay(origin)
        ?? String(localized: "(no Origin header)")
    }

    internal func clearPendingRequest() {
      pendingRequestOrigin = nil
    }

    internal func setHolderNotice(_ notice: String?) {
      holderNotice = notice
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && os(iOS) && targetEnvironment(simulator)
  import CardCore
  import Foundation
  import Network
  import Security
  import UIKit

  /// An explicit simulator launch serves one selected test reader on loopback.
  ///
  /// A normal launch never binds a port or loads the fixture identity.
  @MainActor
  internal enum SimulatorScsHost {
    private static let setupSeconds = 30
    private static let discoveryPollMilliseconds = 200
    private static var server: ScsServer?

    private static var lockObserver: (any NSObjectProtocol)?
    private static var task: UIBackgroundTaskIdentifier = .invalid

    private static func expire() {
      if let lockObserver { NotificationCenter.default.removeObserver(lockObserver) }
      lockObserver = nil
      server?.stop()
      server = nil
      if task != .invalid {
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
      }
    }

    internal static func start() {
      guard UIDevice.current.userInterfaceIdiom == .pad, server == nil,
        let fixture = try? SimulatorScsFixture()
      else { return }
      if ProcessInfo.processInfo.arguments.contains("--test-ipad-scs-paired") {
        #if REFINEID_REMOTE_CARD
          Task { await waitForPhone(fixture) }
        #endif
        return
      }
      guard let session = try? VirtualScsSession(origin: fixture.origin) else { return }
      listen(fixture, backend: session.backend, cancel: nil) {
        // The in-memory pair lives only for the lifetime of the fixture.
      }
    }

    #if REFINEID_REMOTE_CARD
      private static func waitForPhone(_ fixture: SimulatorScsFixture) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(setupSeconds))
        while ContinuousClock.now < deadline, !Task.isCancelled {
          if let reader = PersistentTokenRegistry.shared.scsReader(origin: fixture.origin) {
            listen(
              fixture, backend: reader.backend,
              cancel: { token, action in reader.withCancellation(token, action) },
              reset: { reader.stop() })
            return
          }
          do { try await Task.sleep(for: .milliseconds(discoveryPollMilliseconds)) } catch {
            return
          }
        }
      }
    #endif

    private static func listen(
      _ fixture: SimulatorScsFixture,
      backend: ScsPairedSigningBackend,
      cancel: (@Sendable (ScsPromptCancellationToken, () -> Data) -> Data)?,
      reset: @escaping @Sendable () -> Void
    ) {
      let listener = ScsServer(
        limits: .standard, backend: backend,
        cardCancellationHook: cancel,
        resetBackendHook: reset,
        makeParameters: { fixture.parameters },
        observeState: { _ in
          // The harness checks the port over HTTPS.
        },
        onStatusFailure: { error in
          if error != nil {
            ScsLog.error("simulator: SCS listener unavailable")
            Task { @MainActor in expire() }
          }
        }
      )
      server = listener
      lockObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
        object: nil, queue: .main
      ) { _ in MainActor.assumeIsolated { expire() } }
      listener.start()
      // Bounded simulator experiment. iPadOS may end the window at any time.
      if fixture.safari {
        task = UIApplication.shared.beginBackgroundTask(withName: "SCS browser test") {
          expire()
        }
      }
    }
  }
#endif

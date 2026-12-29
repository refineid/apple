// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && os(iOS) && targetEnvironment(simulator)
  import CardCore
  import Foundation
  import Network
  import Security
  import UIKit

  /// An explicit simulator launch serves the virtual card on loopback.
  ///
  /// A normal launch never binds a port or loads the fixture identity.
  @MainActor
  internal enum SimulatorScsHost {
    private static var server: ScsServer?

    internal static func start() {
      guard UIDevice.current.userInterfaceIdiom == .pad, server == nil,
        let fixture = try? SimulatorScsFixture()
      else { return }
      let listener = ScsServer(
        limits: .standard, backend: fixture.reader,
        cardCancellationHook: nil,
        resetBackendHook: {
          // No live reader state survives this fixture.
        },
        makeParameters: { fixture.parameters },
        observeState: { _ in
          // The harness checks the port over HTTPS.
        },
        onStatusFailure: { error in
          if error != nil { ScsLog.error("simulator: SCS listener unavailable") }
        }
      )
      server = listener
      listener.start()
    }
  }
#endif

// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// The app under test, launched the one way every test in this bundle
/// needs it.
///
/// One place decides what the app is told at launch, so a flag cannot be
/// present in one test and forgotten in the next -- a difference that
/// would show up as an unexplained prompt halfway through a run on a
/// device nobody is watching.
@MainActor
internal enum UITestApp {
  /// Access number for the synthetic citizen card.
  internal static let virtualCardNumber = "123456"

  /// How long a control may take to appear before the run fails it.
  ///
  /// Card journeys wait on the antenna, the reader and the network, so
  /// every visibility assertion below shares this one bound instead of
  /// each helper inventing its own idea of "too long".
  internal static let appearTimeout: TimeInterval = 10

  /// The launch argument that turns remote use on for one test run.
  ///
  /// It must match `RemoteAccessGate.enabledLaunchArgument`. Remote use is
  /// off by default, and off the window asks for no pairing code.
  internal static let remoteUseOnArgument = "--remote-access-on"

  #if os(iOS)
    /// The Files picker uses a close icon or a Cancel button depending on the OS.
    internal static func cancelDocumentPicker(in app: XCUIApplication) {
      let cancel = app.buttons.matching(
        NSPredicate(format: "label IN %@", ["Cancel", "Close", "Kumoa", "Peruuta", "Sulje"])
      ).firstMatch
      // A cold launch of Files can use the entire appearance timeout.
      guard cancel.waitForExistence(timeout: appearTimeout) else {
        XCTFail("Files did not open")
        return
      }
      // On Duo, Files exposes Cancel while moving it into the sheet.
      // Let the system settle before sending the single tap.
      var previous: CGRect?
      let ready = XCTNSPredicateExpectation(
        predicate: NSPredicate { _, _ in
          MainActor.assumeIsolated {
            guard cancel.exists, cancel.isHittable else {
              previous = nil
              return false
            }
            let frame = cancel.frame
            defer { previous = frame }
            return !frame.isEmpty && frame == previous
          }
        }, object: cancel)
      guard XCTWaiter.wait(for: [ready], timeout: appearTimeout) == .completed else {
        XCTFail("Files did not settle")
        return
      }
      cancel.tap()
      XCTAssertTrue(cancel.waitForNonExistence(timeout: appearTimeout), "Files did not close")
    }
  #endif

  /// Launches the app under test in a stated language.
  ///
  /// The language is pinned rather than inherited. A run on a Mac set
  /// to Finnish draws Finnish control titles, and a test that matched
  /// the English title found no control at all and blamed the window.
  /// Naming the language keeps a matched title a fact about the app
  /// rather than about the machine, and lets a test ask for a
  /// translation deliberately.
  internal static func launch() -> XCUIApplication {
    Self.launch(language: "en")
  }

  /// Launches the app under test in the named language.
  internal static func launch(language: String) -> XCUIApplication {
    Self.launch(language: language, arguments: [])
  }

  /// Launches the app under test with further arguments of its own.
  internal static func launch(arguments: [String]) -> XCUIApplication {
    Self.launch(language: "en", arguments: arguments)
  }

  /// Launches a deterministic virtual card scenario with no hardware or secret.
  internal static func launchVirtualCard(
    scenario: String
  ) -> XCUIApplication {
    Self.launch(arguments: ["--virtual-card", scenario])
  }

  /// Enters virtual mode with no card so all test state is configured in UI.
  internal static func launchVirtualCard() -> XCUIApplication {
    Self.launchVirtualCard(scenario: "absent")
  }

  /// Launches the app under test in the named language, with further
  /// arguments only the test asking for them needs.
  internal static func launch(
    language: String,
    arguments: [String]
  ) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments +=
      [
        "--ui-test",
        "-AppleLanguages", "(\(language))",
        "--ui-test-disable-motion",
      ] + arguments
    app.launch()
    return app
  }
}

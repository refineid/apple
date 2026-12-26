// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Card setup, driven the way a holder drives it: type the access number,
/// then observe that the hold starts by itself.
///
/// The value comes from the test runner's environment and is never
/// written down here. Physical-card tests require an explicit opt-in; after
/// that opt-in use an empty NFC field.
@MainActor
internal final class CardSetupUITests: XCTestCase {
  // MARK: Overridden Functions

  override internal func setUpWithError() throws {
    try super.setUpWithError()
    try XCTSkipUnless(
      UITestEnvironment.realCardTestsEnabled,
      "Set TEST_RUNNER_\(UITestEnvironment.realCardTestsVariable)=1 to run physical-card tests")
  }

  override internal func tearDownWithError() throws {
    MainActor.assumeIsolated {
      XCUIApplication().terminate()
    }
    try super.tearDownWithError()
  }

  // MARK: Functions

  /// Enters the access number and asserts that the hold starts by itself.
  ///
  /// No card is needed: the prompt dismissing proves the hold started,
  /// and the NFC sheet waits for a card that never comes until the run
  /// ends the app.
  internal func testCompleteEntryStartsTheHoldThroughGUI() {
    let app = UITestApp.launch()
    // Synthetic input only. Leave the NFC field empty for this test.
    let entered = CardSetupScreen.enterCredentials(
      cardAccessNumber: "123456",
      in: app)
    XCTAssertTrue(
      entered,
      "the card access number field could not be filled")

    let field = app.descendants(matching: .any)[
      UITestIdentifiers.cardAccessNumberField
    ]
    let dismissed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"),
      object: field)
    XCTAssertEqual(
      XCTWaiter.wait(for: [dismissed], timeout: 10),
      .completed,
      "a complete entry did not start the hold by itself")
  }
}

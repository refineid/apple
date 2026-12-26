// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import XCTest

  /// Taking a factory-fresh card into use on the Mac, end to end.
  ///
  /// A factory-fresh virtual card replaces the window with the
  /// activation form, the holder enters the activation PIN and chooses
  /// PIN 1 and PIN 2, confirms, and the window names the holder. No
  /// live card: the activation PIN is 1234567.
  @MainActor
  internal final class MacActivationJourneyUITests: XCTestCase {
    /// The virtual card's activation PIN.
    private static let activationEntry = "1234567"

    /// The PIN 1 and PIN 2 the journeys choose.
    private static let titleInset: CGFloat = 15
    private static let centerDivisor: CGFloat = 2
    private static let dragHold: TimeInterval = 0.2
    private static let pin1 = "1234"
    private static let pin2 = "123456"

    /// Types `text` into `field`, replacing whatever it holds.
    private func fill(_ field: XCUIElement, with text: String) {
      field.click()
      field.typeKey("a", modifierFlags: .command)
      field.typeText(text)
    }

    /// Activating the factory-fresh card names its holder.
    internal func testActivateFactoryFreshCard() {
      let app = UITestApp.launch(
        arguments: ["--virtual-card", "factory-fresh-reader", "--hide-diagnostics"])
      defer { app.terminate() }
      let window = openStatusWindow(app)
      let title = window.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: window.frame.width / Self.centerDivisor, dy: Self.titleInset))
      title.click(
        forDuration: Self.dragHold,
        thenDragTo: title.withOffset(
          CGVector(dx: 0, dy: -window.frame.minY)))
      let entry = window.secureTextFields[UITestIdentifiers.managementActivationEntry].firstMatch
      XCTAssertTrue(
        entry.waitForExistence(timeout: UITestApp.appearTimeout),
        "no activation form for the factory-fresh card")
      fill(entry, with: Self.activationEntry)
      fill(
        window.secureTextFields[UITestIdentifiers.managementActivationPin1].firstMatch,
        with: Self.pin1)
      fill(
        window.secureTextFields[UITestIdentifiers.managementActivationPin1Repeat].firstMatch,
        with: Self.pin1)
      fill(
        window.secureTextFields[UITestIdentifiers.managementActivationPin2].firstMatch,
        with: Self.pin2)
      fill(
        window.secureTextFields[UITestIdentifiers.managementActivationPin2Repeat].firstMatch,
        with: Self.pin2)
      window.buttons[UITestIdentifiers.managementActivate].firstMatch.click()
      let sheet = window.sheets.firstMatch
      XCTAssertTrue(
        sheet.waitForExistence(timeout: UITestApp.appearTimeout),
        "no confirmation for the activation")
      sheet.buttons[UITestIdentifiers.managementConfirm].firstMatch.click()
      let holder = window.staticTexts["loginIdentityStatus"].firstMatch
      XCTAssertTrue(holder.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertEqual(holder.value as? String, "DOE JANE")
      XCTAssertFalse(entry.exists)
      XCTAssertTrue(window.buttons[UITestIdentifiers.pinCodesButton].firstMatch.exists)
    }
  }

#endif

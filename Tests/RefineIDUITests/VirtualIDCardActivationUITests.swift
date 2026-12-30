// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import XCTest

  /// Activating and managing the virtual card through the visible GUI.
  @MainActor
  internal final class VirtualIDCardActivationUITests: XCTestCase {
    override internal func setUp() {
      super.setUp()
      continueAfterFailure = false
    }

    override internal func tearDown() {
      MainActor.assumeIsolated {
        XCUIApplication().terminate()
      }
      continueAfterFailure = true
      super.tearDown()
    }

    internal func testFactoryFreshNFCCardActivatesThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("factory-fresh-nfc", in: app)
      connect(accessNumber: UITestApp.virtualCardNumber, in: app)

      fillSecure("managementActivationEntry", with: "1234567", in: app)
      fillSecure("managementActivationPin1", with: "4567", in: app)
      fillSecure("managementActivationPin1Repeat", with: "4567", in: app)
      fillSecure("managementActivationPin2", with: "654321", in: app)
      fillSecure("managementActivationPin2Repeat", with: "654321", in: app)
      commit(action: UITestIdentifiers.managementActivate, in: app)

      let setupActions = app.buttons[UITestIdentifiers.cardActions]
      guard setupActions.waitForExistence(timeout: UITestApp.appearTimeout) else {
        let visibleFeedback = app.staticTexts.allElementsBoundByIndex
          .map(\.label)
          .filter { !$0.isEmpty }
          .joined(separator: " | ")
        openEditor(in: app)
        let pin1Factory = app.switches["virtualCardPIN1Factory"]
        let pin2Factory = app.switches["virtualCardPIN2Factory"]
        scrollTo(pin1Factory, in: app)
        XCTAssertTrue(pin1Factory.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertTrue(pin2Factory.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTFail(
          "successful activation did not reveal authentication; "
            + "feedback=\(visibleFeedback); "
            + "PIN 1 factory=\(String(describing: pin1Factory.value)), "
            + "PIN 2 factory=\(String(describing: pin2Factory.value))")
        return
      }
    }

    internal func testNFCActivationReopensFromCard() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard(scenario: "factory-fresh-nfc")
      connect(accessNumber: UITestApp.virtualCardNumber, in: app)
      checkActivationReturn(in: app)
    }

    internal func testCardAccessNumberAcceptsDirectGUIInput() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      let auth = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertTrue(auth.waitForExistence(timeout: UITestApp.appearTimeout))
      auth.tap()
      let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
      XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
      focusAndType(field, value: "12345", in: app)
      let masked = field.value as? String == "•••••"
      XCTAssertTrue(masked, "the partial CAN must stay masked")
    }

    internal func testWirelessSetupOffersOnlyCardAndVerification() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("activated-nfc", in: app)

      XCTAssertFalse(app.buttons[UITestIdentifiers.setupAuthenticate].exists)
      XCTAssertFalse(app.buttons["phoneTravelDocument"].exists)
      attachScreenshot(app.screenshot(), named: "NFC-home")
      var previousButton: XCUIElement?
      for action in [
        UITestIdentifiers.signDocuments,
        UITestIdentifiers.verifyDocuments,
        UITestIdentifiers.cardActions,
      ] {
        let button = app.buttons[action]
        XCTAssertTrue(
          button.waitForExistence(timeout: UITestApp.appearTimeout),
          "wireless setup hid \(action)")
        XCTAssertEqual(button.isEnabled, action != UITestIdentifiers.signDocuments)
        if let previousButton {
          XCTAssertLessThanOrEqual(previousButton.frame.maxX, button.frame.minX)
        }
        previousButton = button
      }
      XCTAssertFalse(
        app.buttons[UITestIdentifiers.pinCodesButton].exists,
        "PIN management is offered before any identity exists")
      XCTAssertFalse(
        app.secureTextFields[UITestIdentifiers.cardAccessNumberField].exists,
        "setup asks for the CAN before it is needed")

      let auth = app.buttons[UITestIdentifiers.cardActions]
      auth.tap()
      let can = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
      XCTAssertTrue(can.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(
        app.secureTextFields[UITestIdentifiers.pin1Field].exists,
        "setup asks for no PIN")
      XCTAssertFalse(
        app.buttons[UITestIdentifiers.primeStartButton].exists,
        "personal setup keeps a start button")

      focusAndType(can, value: UITestApp.virtualCardNumber, in: app)
      let dismissed = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "exists == false"),
        object: can)
      XCTAssertEqual(
        XCTWaiter.wait(for: [dismissed], timeout: UITestApp.appearTimeout),
        .completed,
        "a complete entry did not start the hold by itself")
    }

    internal func testActivatedNFCCardRevealsAuthenticationThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("activated-nfc", in: app)

      XCTAssertTrue(
        app.buttons[UITestIdentifiers.cardActions]
          .waitForExistence(timeout: UITestApp.appearTimeout),
        "initial setup did not offer authentication")
      connect(accessNumber: UITestApp.virtualCardNumber, in: app)

      XCTAssertTrue(
        app.staticTexts[UITestIdentifiers.identityStatus]
          .waitForExistence(timeout: UITestApp.appearTimeout),
        "activated card did not continue directly through authentication")
      XCTAssertTrue(
        app.buttons[UITestIdentifiers.signDocuments]
          .waitForExistence(timeout: UITestApp.appearTimeout),
        "validated NFC card did not reveal document signing")
    }

    internal func testCompleteEntryStartsTheHoldWithoutATapThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("activated-nfc", in: app)

      let auth = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertTrue(auth.waitForExistence(timeout: UITestApp.appearTimeout))
      auth.tap()
      let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
      XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
      focusAndType(field, value: UITestApp.virtualCardNumber, in: app)

      let dismissed = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "exists == false"),
        object: field)
      XCTAssertEqual(
        XCTWaiter.wait(for: [dismissed], timeout: UITestApp.appearTimeout),
        .completed,
        "a complete entry did not start the hold by itself")
      XCTAssertTrue(
        app.staticTexts[UITestIdentifiers.identityStatus]
          .waitForExistence(timeout: UITestApp.appearTimeout),
        "the automatically started hold registered no identity")
    }

    internal func testWrongCardAccessNumberOpensCorrectionThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("activated-nfc", in: app)
      let auth = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertTrue(auth.waitForExistence(timeout: UITestApp.appearTimeout))
      auth.tap()
      let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
      focusAndType(field, value: "654321", in: app)

      // The correction screen reuses the identifier. A fast read can replace
      // the original field between snapshots without an observable dismissal.
      assertEmptyAccessNumber(field)
      XCTAssertFalse(app.buttons[UITestIdentifiers.managementActivate].exists)
      XCTAssertFalse(app.staticTexts[UITestIdentifiers.identityStatus].exists)
      focusAndType(field, value: UITestApp.virtualCardNumber, in: app)
      XCTAssertTrue(
        app.staticTexts[UITestIdentifiers.identityStatus]
          .waitForExistence(timeout: UITestApp.appearTimeout))
    }

    internal func testConnectionFailureOpensAFreshRetryThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      openEditor(in: app)
      selectMenu(
        identifier: UITestIdentifiers.virtualCardScenario,
        option: "activated-nfc",
        in: app,
        optionIdentifier: "virtualCardScenarioOption.activated-nfc")
      selectMenu(
        identifier: UITestIdentifiers.virtualCardFault,
        option: "nfcDisconnectBeforeConnection",
        in: app,
        optionIdentifier:
          "virtualCardFaultOption.nfcDisconnectBeforeConnection",
        scrolling: true)
      applyEditor(in: app)
      connect(accessNumber: UITestApp.virtualCardNumber, in: app)

      let auth = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertTrue(auth.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(
        app.staticTexts["The identity card could not be read. Try again."]
          .waitForExistence(timeout: UITestApp.appearTimeout))
      auth.tap()

      let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
      XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
      assertEmptyAccessNumber(field)
    }

    private func assertEmptyAccessNumber(_ field: XCUIElement) {
      let cleared = XCTNSPredicateExpectation(
        predicate: NSPredicate(
          format: "exists == true AND hittable == true AND "
            + "(value == nil OR value == '' OR value == placeholderValue)"
        ),
        object: field)
      XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: UITestApp.appearTimeout), .completed)
    }

    internal func testPartialActivationRequestsOnlyPIN2ThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("partial-activation-nfc", in: app)

      connect(accessNumber: UITestApp.virtualCardNumber, in: app)

      XCTAssertTrue(
        app.secureTextFields["managementActivationPin2"]
          .waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.secureTextFields["managementActivationPin1"].exists)
      checkActivationReturn(in: app)
      XCTAssertTrue(
        app.secureTextFields["managementActivationPin2"]
          .waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.secureTextFields["managementActivationPin1"].exists)
    }
  }
#endif

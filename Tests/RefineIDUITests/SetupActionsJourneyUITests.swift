// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import XCTest

  /// The setup actions in one journey: signing opens and closes, then
  /// authentication prompts, starts its own hold, and registers.
  ///
  /// The signing leg guards the navigation, not the signature: leaving
  /// the signing screen must return to setup, never re-present signing
  /// over whatever opens next.
  @MainActor
  internal final class SetupActionsJourneyUITests: XCTestCase {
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

    #if targetEnvironment(simulator) && FEATURE_ORGANIZATION_CARD
      internal func testSwitchCardKindBothWaysWithLoginOpen() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = UITestApp.launchVirtualCard(scenario: "activated-nfc")
        let login = app.buttons[UITestIdentifiers.setupAuthenticate]
        XCTAssertTrue(login.waitForExistence(timeout: UITestApp.appearTimeout))
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launchArguments = ["-AppleLanguages", "(en)"]
        settings.launch()
        defer { settings.terminate() }
        openAppSettings(settings)
        let toggle = settings.switches["Organization Card"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: UITestApp.appearTimeout))
        let wasOn = toggle.value as? String == "1"
        defer {
          settings.activate()
          if toggle.exists, (toggle.value as? String == "1") != wasOn {
            setOrganizationCard(wasOn, toggle: toggle)
          }
        }
        if !wasOn { setOrganizationCard(true, toggle: toggle) }
        app.activate()
        login.tap()
        let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
        XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertTrue(field.label.contains("PIN 1"))
        let reveal = app.buttons["cardAccessNumberReveal"]
        // Leave an incomplete draft on each side of the Settings round trip.
        for enabled in [false, true, false] {
          focusAndType(field, value: "12", in: app)
          XCTAssertTrue(reveal.isEnabled)
          settings.activate()
          XCTAssertTrue(toggle.waitForExistence(timeout: UITestApp.appearTimeout))
          setOrganizationCard(enabled, toggle: toggle)
          app.activate()
          let label =
            enabled
            ? NSPredicate(format: "label CONTAINS %@", "PIN 1")
            : NSPredicate(format: "label == %@", "Card Access Number (CAN)")
          let changed = XCTNSPredicateExpectation(predicate: label, object: field)
          XCTAssertEqual(
            XCTWaiter.wait(for: [changed], timeout: UITestApp.appearTimeout), .completed)
          XCTAssertEqual(app.buttons[UITestIdentifiers.primeStartButton].exists, enabled)
          XCTAssertFalse(reveal.isEnabled)
        }
        focusAndType(field, value: "123456", in: app)
        XCTAssertTrue(
          app.staticTexts[UITestIdentifiers.identityStatus]
            .waitForExistence(timeout: UITestApp.appearTimeout))
      }

      private func setOrganizationCard(_ enabled: Bool, toggle: XCUIElement) {
        let knob = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        knob.tap()
        let changed = XCTNSPredicateExpectation(
          predicate: NSPredicate(format: "value == %@", enabled ? "1" : "0"), object: toggle)
        XCTAssertEqual(
          XCTWaiter.wait(for: [changed], timeout: UITestApp.appearTimeout), .completed)
      }
    #endif

    internal func testOrganizationSettingSelectsTheSupportedCredential() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launch(
        arguments: ["--virtual-card", "absent", "-organizationCardEnabled", "YES"])
      applyScenario("activated-nfc", in: app)
      let auth = app.buttons[UITestIdentifiers.setupAuthenticate]
      XCTAssertTrue(auth.waitForExistence(timeout: UITestApp.appearTimeout))
      auth.tap()
      let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
      XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
      #if FEATURE_ORGANIZATION_CARD
        XCTAssertTrue(app.buttons[UITestIdentifiers.primeStartButton].exists)
        XCTAssertTrue(field.label.contains("PIN 1"))
        app.navigationBars.buttons.firstMatch.tap()
        openEditor(in: app)
        let pending = app.buttons["virtualCardSigningPending"]
        scrollTo(pending, in: app)
        XCTAssertTrue(pending.waitForExistence(timeout: UITestApp.appearTimeout))
        pending.tap()
        applyEditor(in: app)
        app.buttons[UITestIdentifiers.signDocuments].tap()
        XCTAssertTrue(
          app.secureTextFields["signingPIN2"].waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertFalse(app.secureTextFields["signingCardAccessNumber"].exists)
      #else
        XCTAssertFalse(field.label.contains("PIN 1"))
      #endif
    }

    /// Use a registered virtual identity to exercise the operation picker.
    ///
    /// No credential is typed or sent to a card.
    internal func testOrganizationIdentityOpensPINManagementWithoutCAN() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      #if FEATURE_ORGANIZATION_CARD
        let app = UITestApp.launch(
          arguments: ["--virtual-card", "registered-nfc", "-organizationCardEnabled", "YES"])
        openManagement(in: app)
        for (task, field) in [
          ("Change PIN 1", "managementChangePIN1Current"),
          ("Change PIN 2", "managementChangePIN2Current"),
          ("Reset PIN 1", "managementResetPIN1Puk"),
          ("Reset PIN 2", "managementResetPIN2Puk"),
        ] {
          selectMenu(identifier: UITestIdentifiers.managementTask, option: task, in: app)
          XCTAssertTrue(
            app.secureTextFields[field].waitForExistence(timeout: UITestApp.appearTimeout))
          XCTAssertFalse(app.secureTextFields["managementCardAccessNumber"].exists)
          XCTAssertFalse(app.buttons["managementReadCard"].exists)
        }
      #else
        throw XCTSkip("Organization cards are disabled in this build")
      #endif
    }

    internal func testPhoneTravelDocumentOpensOnlyFromCardMenu() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("activated-nfc", in: app)
      let menu = app.buttons["phoneCardMenu"]
      XCTAssertTrue(menu.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.buttons["setupTravelDocument"].exists)
      XCTAssertFalse(app.buttons["travelDocumentRow"].exists)
      let travel = app.buttons["phoneTravelDocument"]
      XCTAssertFalse(travel.exists)
      let can = app.secureTextFields["travelDocumentCanField"]
      XCTAssertFalse(can.exists)
      menu.tap()
      XCTAssertTrue(travel.waitForExistence(timeout: UITestApp.appearTimeout))
      travel.tap()
      XCTAssertTrue(can.waitForExistence(timeout: UITestApp.appearTimeout))
    }

    internal func testCancelVerificationReturnsToSetup() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("activated-nfc", in: app)
      let verify = app.buttons[UITestIdentifiers.verifyDocuments]
      XCTAssertTrue(verify.waitForExistence(timeout: UITestApp.appearTimeout))
      verify.tap()
      UITestApp.cancelDocumentPicker(in: app)
      XCTAssertTrue(verify.waitForExistence(timeout: UITestApp.appearTimeout))
    }

    internal func testCancelSigningThenAuthenticateReachesIdentityThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launch(arguments: [
        "--virtual-card", "absent", "-organizationCardEnabled", "NO",
      ])
      applyScenario("activated-nfc", in: app)

      let sign = app.buttons[UITestIdentifiers.signDocuments]
      XCTAssertTrue(sign.waitForExistence(timeout: UITestApp.appearTimeout))
      sign.tap()
      UITestApp.cancelDocumentPicker(in: app)

      let auth = app.buttons[UITestIdentifiers.setupAuthenticate]
      XCTAssertTrue(
        auth.waitForExistence(timeout: UITestApp.appearTimeout),
        "leaving signing did not return to the setup actions")
      auth.tap()
      let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
      XCTAssertTrue(
        field.waitForExistence(timeout: UITestApp.appearTimeout),
        "authentication did not prompt for the CAN")
      focusAndType(field, value: "123456", in: app)
      XCTAssertTrue(
        app.staticTexts[UITestIdentifiers.identityStatus]
          .waitForExistence(timeout: 60),
        "the hold registered no identity")
      XCTAssertTrue(app.buttons["phoneCardMenu"].waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.buttons["travelDocumentRow"].exists)
      XCTAssertFalse(app.secureTextFields["travelDocumentCanField"].exists)
    }
  }

#endif

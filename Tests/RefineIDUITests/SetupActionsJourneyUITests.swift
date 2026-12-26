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

    #if FEATURE_ORGANIZATION_CARD
      internal func testOrganizationModeLabelsItsCredentialAndOmitsCanFromSigning() {
        let app = UITestApp.launch(
          arguments: ["--virtual-card", "absent", "-organizationCardEnabled", "YES"])
        applyScenario("activated-nfc", in: app)
        let auth = app.buttons[UITestIdentifiers.setupAuthenticate]
        XCTAssertTrue(auth.waitForExistence(timeout: UITestApp.appearTimeout))
        auth.tap()
        let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
        XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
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
      }

    #else
      /// A stale organization switch from an earlier build must not
      /// switch the entry to an organization PIN 1 in a build without
      /// organization-card support.
      internal func testStaleOrganizationSwitchShowsCardAccessNumberEntry() {
        let app = UITestApp.launch(
          arguments: ["--virtual-card", "absent", "-organizationCardEnabled", "YES"])
        applyScenario("activated-nfc", in: app)
        let auth = app.buttons[UITestIdentifiers.setupAuthenticate]
        XCTAssertTrue(auth.waitForExistence(timeout: UITestApp.appearTimeout))
        auth.tap()
        let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
        XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertFalse(field.label.contains("PIN 1"))
      }
    #endif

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

    internal func testIPadShowsOnlyEmptyBoxesForPairing() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
      let app = UITestApp.launchVirtualCard()
      let pair = app.buttons[UITestIdentifiers.connectRemoteReader]
      XCTAssertTrue(pair.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.buttons["setupTravelDocument"].exists)
      XCTAssertFalse(app.buttons["readerDocumentMenu"].exists)
      XCTAssertFalse(app.buttons["phoneCardMenu"].exists)
      XCTAssertFalse(app.secureTextFields["travelDocumentCanField"].exists)
      XCTAssertFalse(app.buttons[UITestIdentifiers.setupAuthenticate].exists)
      XCTAssertFalse(app.buttons[UITestIdentifiers.signDocuments].exists)
      pair.tap()
      let code = app.textFields["pairingCodeEntry"]
      XCTAssertTrue(code.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.buttons["cancelRemotePairing"].exists)
      XCTAssertFalse(
        app.staticTexts["Enter the code shown on your other device to connect."].exists)
      XCTAssertEqual(code.value as? String ?? "", "")
      XCTAssertTrue(code.placeholderValue?.isEmpty ?? true)
      let alignmentTolerance: CGFloat = 1
      XCTAssertEqual(code.frame.midX, app.frame.midX, accuracy: alignmentTolerance)
      code.typeText("2345")
      XCTAssertEqual(code.value as? String, "2345")
      XCTAssertEqual(code.frame.midX, app.frame.midX, accuracy: alignmentTolerance)
    }

    internal func testCancelVerificationReturnsToSetup() {
      let app = UITestApp.launchVirtualCard()
      applyScenario("activated-nfc", in: app)
      let verify = app.buttons[UITestIdentifiers.verifyDocuments]
      XCTAssertTrue(verify.waitForExistence(timeout: UITestApp.appearTimeout))
      verify.tap()
      UITestApp.cancelDocumentPicker(in: app)
      XCTAssertTrue(verify.waitForExistence(timeout: UITestApp.appearTimeout))
    }

    internal func testCancelSigningThenAuthenticateReachesIdentityThroughGUI() {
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

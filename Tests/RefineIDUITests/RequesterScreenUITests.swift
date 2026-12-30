// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_REMOTE_CARD

  import XCTest

  /// An iPad without a reader or phone can still verify a document.
  @MainActor
  internal final class RequesterScreenUITests: XCTestCase {
    override internal func setUp() {
      super.setUp()
      continueAfterFailure = false
    }

    override internal func tearDown() {
      MainActor.assumeIsolated {
        XCUIApplication().terminate()
      }
      super.tearDown()
    }

    internal func testRequesterOffersOnlyTheRoutesItCanOpen() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
      let app = UITestApp.launchVirtualCard()
      XCTAssertTrue(
        element(UITestIdentifiers.connectRemoteReader, in: app)
          .waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(element(UITestIdentifiers.verifyDocuments, in: app).exists)
      for disabled in [
        UITestIdentifiers.signDocuments,
        UITestIdentifiers.cardActions,
      ] {
        let button = app.buttons[disabled]
        XCTAssertTrue(button.exists)
        XCTAssertFalse(button.isEnabled)
      }
      for absent in [
        UITestIdentifiers.setupAuthenticate,
        UITestIdentifiers.pinCodesButton,
        UITestIdentifiers.forgetCardIdentityButton,
        UITestIdentifiers.remoteAccessToggle,
        UITestIdentifiers.cardAccessNumberField,
        UITestIdentifiers.pin1Field,
        UITestIdentifiers.pairingCodeEntry,
      ] {
        XCTAssertFalse(element(absent, in: app).exists, "\(absent) is unavailable without a card")
      }
    }

    /// A record without a live identity cannot offer signing or invent a name.
    internal func testRememberedPairWithoutIdentityOffersNoSignature() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
      let app = UITestApp.launch(arguments: ["--virtual-card", "absent", "--pretend-paired"])
      XCTAssertTrue(
        element(UITestIdentifiers.verifyDocuments, in: app)
          .waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(element(UITestIdentifiers.connectingPairedPhone, in: app).exists)
      XCTAssertFalse(app.buttons[UITestIdentifiers.signDocuments].isEnabled)
      XCTAssertFalse(element(UITestIdentifiers.remoteCardHolder, in: app).exists)
      XCTAssertFalse(app.buttons[UITestIdentifiers.cardActions].isEnabled)
      XCTAssertFalse(element(UITestIdentifiers.pairingCodeEntry, in: app).exists)
      XCTAssertFalse(app.buttons["remoteTravelDocument"].exists)
      XCTAssertTrue(
        element(UITestIdentifiers.connectRemoteReader, in: app)
          .waitForExistence(timeout: UITestApp.appearTimeout))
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
      XCTAssertFalse(app.buttons[UITestIdentifiers.signDocuments].isEnabled)
      pair.tap()
      let code = app.textFields[UITestIdentifiers.pairingCodeEntry]
      XCTAssertTrue(code.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.buttons["cancelRemotePairing"].exists)
      XCTAssertFalse(
        app.staticTexts["Enter the code shown on your other device to connect."].exists)
      XCTAssertEqual(code.value as? String ?? "", "")
      XCTAssertTrue(code.placeholderValue?.isEmpty ?? true)
      let heading = app.staticTexts["Pairing code"]
      XCTAssertTrue(heading.exists)
      XCTAssertLessThan(heading.frame.maxY, code.frame.minY)
      let alignmentTolerance: CGFloat = 1
      XCTAssertEqual(heading.frame.midX, code.frame.midX, accuracy: alignmentTolerance)
      XCTAssertEqual(code.frame.midX, app.frame.midX, accuracy: alignmentTolerance)
      code.typeText("2345")
      XCTAssertEqual(code.value as? String, "2345")
      XCTAssertEqual(code.frame.midX, app.frame.midX, accuracy: alignmentTolerance)
    }

    /// A document is verified without a card, a phone, or an identity.
    internal func testVerifyOpensAndReturns() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
      let app = UITestApp.launchVirtualCard()
      let verify = element(UITestIdentifiers.verifyDocuments, in: app)
      XCTAssertTrue(verify.waitForExistence(timeout: UITestApp.appearTimeout))
      verify.tap()

      UITestApp.cancelDocumentPicker(in: app)

      XCTAssertTrue(
        element(UITestIdentifiers.connectRemoteReader, in: app)
          .waitForExistence(timeout: UITestApp.appearTimeout),
        "leaving verification did not return to the two routes")
      XCTAssertEqual(
        app.state, .runningForeground,
        "the app did not survive opening verification")
    }

    /// Finds a control by identifier whatever element type it took.
    ///
    /// A row that carries an identifier may report as a button, a cell or
    /// a static text depending on how the platform lays the form out, and
    /// the test is asking about the route rather than the shape. One
    /// control can also surface as a wrapper and its label both, so the
    /// first match is taken: the question is whether the route is there,
    /// not how many layers draw it.
    private func element(
      _ identifier: String,
      in app: XCUIApplication
    ) -> XCUIElement {
      app.descendants(matching: .any)[identifier].firstMatch
    }
  }

#endif

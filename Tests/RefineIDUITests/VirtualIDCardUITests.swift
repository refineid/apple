// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import XCTest

  /// Hardware-free journeys configured through the visible Virtual ID Card.
  @MainActor
  internal final class VirtualIDCardUITests: XCTestCase {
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

    internal func testScenarioFactoryFreshNFCRoutesThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      assertScenario("factory-fresh-nfc", destination: .setupActions)
    }

    internal func testScenarioLegacyFactoryFreshNFCRoutesThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      assertScenario("legacy-factory-fresh-nfc", destination: .setupActions)
    }

    internal func testScenarioPartialActivationNFCRoutesThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      assertScenario("partial-activation-nfc", destination: .setupActions)
    }

    private func checkPhoneActions(in app: XCUIApplication, cardEnabled: Bool, travel: Bool = false)
    {
      let sign = app.buttons[UITestIdentifiers.signDocuments]
      let verify = app.buttons[UITestIdentifiers.verifyDocuments]
      let login = app.buttons[UITestIdentifiers.setupAuthenticate]
      let card = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertTrue(sign.exists && verify.exists && login.exists && card.exists)
      XCTAssertEqual(card.isEnabled, travel)
      XCTAssertLessThan(login.frame.midX, card.frame.midX)
      XCTAssertEqual(sign.isEnabled, cardEnabled)
      XCTAssertTrue(verify.isEnabled)
      XCTAssertEqual(login.isEnabled, cardEnabled)
      XCTAssertLessThan(sign.frame.midX, verify.frame.midX)
      XCTAssertLessThan(verify.frame.midX, login.frame.midX)
    }

    #if targetEnvironment(simulator) && REFINEID_REMOTE_CARD
      internal func testPhoneWithoutNFCKeepsActionsBelowPairingWhenRotated() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        checkPairingRotation { app in checkPhoneActions(in: app, cardEnabled: false) }
      }

      internal func testPhoneWithoutNFCVerifiesFiles() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = UITestApp.launch(arguments: ["--hide-diagnostics"])
        let pair = app.buttons[UITestIdentifiers.connectRemoteReader]
        XCTAssertTrue(pair.waitForExistence(timeout: UITestApp.appearTimeout))
        app.buttons[UITestIdentifiers.verifyDocuments].tap()
        UITestApp.cancelDocumentPicker(in: app)
        XCTAssertTrue(pair.waitForExistence(timeout: UITestApp.appearTimeout))
        checkPhoneActions(in: app, cardEnabled: false)
      }

      internal func testPhoneWithoutNFCShowsPairingAboveVerification() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = UITestApp.launch(
          language: "fi",
          arguments: [
            "--hide-diagnostics", "-AppleLocale", "fi_FI",
          ])
        let pair = app.buttons[UITestIdentifiers.connectRemoteReader]
        let verify = app.buttons[UITestIdentifiers.verifyDocuments]
        XCTAssertTrue(pair.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertEqual(pair.label, "RAPP (debug)")
        XCTAssertTrue(verify.exists)
        XCTAssertLessThan(pair.frame.maxY, verify.frame.minY)
        checkPhoneActions(in: app, cardEnabled: false)
        attachScreenshot(app.screenshot(), named: "Travel-pair")
        if #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge {
          let start = hinge.angle
          defer { hinge.angle = start }
          let halfOpen: CGFloat = 0.5
          hinge.angle = .pi * halfOpen
          let besideFold = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
              MainActor.assumeIsolated {
                // The application frame can stay in portrait coordinates on the inner display.
                let window = app.windows.firstMatch.frame
                let card = app.buttons[UITestIdentifiers.cardActions]
                return window.width > window.height && pair.frame.maxX < window.midX
                  && card.frame.maxX < window.midX
              }
            }, object: nil)
          XCTAssertEqual(
            XCTWaiter.wait(for: [besideFold], timeout: UITestApp.appearTimeout), .completed)
          attachScreenshot(app.screenshot(), named: "Travel-bent")
        }
        pair.tap()
        let field = app.textFields[UITestIdentifiers.pairingCodeEntry]
        XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertFalse(pair.exists)
      }
    #endif

    internal func testNFCTravelOpensOnHomeAndCloses() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launch(
        language: "fi",
        arguments: [
          "--virtual-card", "activated-nfc", "--hide-diagnostics", "-AppleLocale", "fi_FI",
        ])
      let menu = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertTrue(menu.waitForExistence(timeout: UITestApp.appearTimeout))
      let verify = app.buttons[UITestIdentifiers.verifyDocuments]
      checkPhoneActions(in: app, cardEnabled: true, travel: true)
      XCTAssertGreaterThan(verify.frame.minY, app.frame.midY)
      attachScreenshot(app.screenshot(), named: "Travel-actions")
      menu.tap()
      app.buttons["phoneTravelDocument"].tap()
      let field = app.secureTextFields["travelDocumentCanField"]
      XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(menu.exists)
      let close = app.buttons["closeHomeDocument"]
      XCTAssertFalse(close.exists)
      field.tap()
      field.typeText("123456")
      let name = app.staticTexts["travelIdentityName"]
      XCTAssertTrue(name.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(
        app.descendants(matching: .any)["showTravelDocumentPortrait"].firstMatch.waitForExistence(
          timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.descendants(matching: .any)["travelDetaildateOfBirth"].firstMatch.exists)
      XCTAssertFalse(
        app.descendants(matching: .any)["travelDetailpersonalNumber"].firstMatch.exists)
      checkPhoneActions(in: app, cardEnabled: false, travel: true)
      XCTAssertFalse(app.buttons[UITestIdentifiers.connectRemoteReader].exists)
      attachScreenshot(app.screenshot(), named: "Travel-home")
      #if targetEnvironment(simulator)
        if #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge {
          checkTravelLayout(
            app, hinge: hinge, expectedName: "Erja Esimerkki", prefix: "Home-",
            nameIdentifier: "travelIdentityName")
          XCTAssertTrue(verify.exists)
        }
      #endif
      menu.tap()
      if !close.exists { showCardActions(in: app) }
      close.tap()
      XCTAssertTrue(menu.waitForExistence(timeout: UITestApp.appearTimeout))
      checkPhoneActions(in: app, cardEnabled: true, travel: true)
      XCTAssertFalse(name.exists)
      XCTAssertFalse(field.exists)
    }

    internal func testScenarioActivatedNFCRoutesThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      assertScenario("activated-nfc", destination: .setupActions)
    }

    internal func testScenarioRegisteredNFCRoutesThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      assertScenario("registered-nfc", destination: .registeredIdentity)
    }

    internal func testRegisteredNFCCardClassifiesAndReturnsToIdentityThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("registered-nfc", in: app)

      let identity = app.staticTexts[UITestIdentifiers.identityStatus]
      XCTAssertTrue(identity.waitForExistence(timeout: UITestApp.appearTimeout))
      openManagement(in: app)

      let back = app.buttons["BackButton"].firstMatch
      XCTAssertTrue(back.waitForExistence(timeout: UITestApp.appearTimeout))
      back.tap()
      XCTAssertTrue(
        identity.waitForExistence(timeout: UITestApp.appearTimeout),
        "dismissing PIN management lost the registered identity origin")
    }

    internal func testRegisteredNFCIdentityRowRemovesTheIdentityAtOnce() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launchVirtualCard()
      applyScenario("registered-nfc", in: app)

      let identity = app.staticTexts[UITestIdentifiers.identityStatus]
      XCTAssertTrue(identity.waitForExistence(timeout: UITestApp.appearTimeout))
      let removeButton = app.buttons[UITestIdentifiers.forgetCardIdentityButton]
      XCTAssertTrue(removeButton.waitForExistence(timeout: UITestApp.appearTimeout))
      removeButton.tap()

      let setupActions = app.buttons[UITestIdentifiers.setupAuthenticate]
      XCTAssertTrue(
        setupActions.waitForExistence(timeout: UITestApp.appearTimeout),
        "removing the identity did not return to card setup")
      XCTAssertFalse(identity.exists)
    }

    internal func testScenarioFactoryFreshReaderRoutesThroughGUI() {
      assertScenario("factory-fresh-reader", destination: .activation)
    }

    internal func testScenarioEstonianInitialPIN2NFCRoutesThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      assertScenario(
        "estonian-initial-pin2-nfc", destination: .registeredIdentity, signing: .changePIN2)
    }

    internal func testScenarioEstonianReadyNFCRoutesThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      assertScenario("estonian-ready-nfc", destination: .registeredIdentity, signing: .ready)
    }

    internal func testScenarioEstonianInitialPIN2ReaderRoutesThroughGUI() {
      assertScenario(
        "estonian-initial-pin2-reader", destination: .readerIdentity, signing: .changePIN2)
    }

    internal func testScenarioEstonianReadyReaderRoutesThroughGUI() {
      assertScenario("estonian-ready-reader", destination: .readerIdentity, signing: .ready)
    }

    internal func testScenarioEstonianPIN2RecoveryReaderRoutesThroughGUI() {
      assertScenario("estonian-pin2-recovery-reader", destination: .readerIdentity)
    }

    internal func testScenarioActivatedReaderRoutesThroughGUI() {
      assertScenario("activated-reader", destination: .readerIdentity)
    }

    internal func testScenarioPIN1RecoveryReaderRoutesThroughGUI() {
      assertScenario("pin1-recovery-reader", destination: .readerIdentity)
    }

    internal func testScenarioPIN2RecoveryReaderRoutesThroughGUI() {
      assertScenario("pin2-recovery-reader", destination: .readerIdentity)
    }

    internal func testScenarioPUKRecoveryRefusedReaderRoutesThroughGUI() {
      assertScenario("puk-recovery-refused-reader", destination: .readerIdentity)
    }

    internal func testScenarioAbsentCardRoutesThroughGUI() {
      assertScenario("absent", destination: .setupActions)
    }

    internal func testFaultPresetNoFaultIsConfiguredThroughGUI() {
      assertFaultPreset("noFault")
    }

    internal func testFaultPresetNFCDisconnectIsConfiguredThroughGUI() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      assertFaultPreset("nfcDisconnectBeforeConnection")
    }

    internal func testFaultPresetReaderCounterFailureIsConfiguredThroughGUI() {
      assertFaultPreset("readerFailsCounterQuery")
    }

    internal func testFaultPresetCardRemovalDuringPINChangeIsConfiguredThroughGUI() {
      assertFaultPreset("cardRemovedDuringPINChange")
    }

    internal func testFaultPresetLostPIN1ActivationResponseIsConfiguredThroughGUI() {
      assertFaultPreset("responseLostAfterPIN1Activation")
    }

    internal func testFaultPresetLostPIN2ActivationResponseIsConfiguredThroughGUI() {
      assertFaultPreset("responseLostAfterPIN2Activation")
    }

    internal func testFaultPresetCertificateReadFailureIsConfiguredThroughGUI() {
      assertFaultPreset("certificateReadFailure")
    }

    internal func testFaultPresetTokenPublicationFailureIsConfiguredThroughGUI() {
      assertFaultPreset("tokenPublicationFailure")
    }

    internal func testFaultPresetCardRemovalDuringSignatureIsConfiguredThroughGUI() {
      assertFaultPreset("cardRemovedDuringSignature")
    }

    internal func testFaultPresetLostSignatureResponseIsConfiguredThroughGUI() {
      assertFaultPreset("responseLostAfterSignature")
    }

  }
#endif

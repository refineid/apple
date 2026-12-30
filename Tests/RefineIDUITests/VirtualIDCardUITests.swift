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

    internal func testNFCTravelOpensOnHomeAndCloses() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launch(arguments: [
        "--virtual-card", "activated-nfc", "--hide-diagnostics",
      ])
      let menu = app.buttons["phoneCardMenu"]
      XCTAssertTrue(menu.waitForExistence(timeout: UITestApp.appearTimeout))
      menu.tap()
      app.buttons["phoneTravelDocument"].tap()
      let field = app.secureTextFields["travelDocumentCanField"]
      XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(menu.exists)
      let close = app.buttons["closeHomeDocument"]
      XCTAssertTrue(close.exists)
      field.tap()
      field.typeText("123456")
      let name = app.staticTexts["travelIdentityName"]
      XCTAssertTrue(name.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(close.exists)
      XCTAssertFalse(app.descendants(matching: .any)["travelDetaildateOfBirth"].firstMatch.exists)
      XCTAssertFalse(
        app.descendants(matching: .any)["travelDetailpersonalNumber"].firstMatch.exists)
      attachScreenshot(app.screenshot(), named: "Travel-home")
      close.tap()
      XCTAssertTrue(menu.waitForExistence(timeout: UITestApp.appearTimeout))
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

      let back = app.navigationBars.buttons.firstMatch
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

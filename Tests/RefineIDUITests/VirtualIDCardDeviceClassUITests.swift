// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import XCTest

  /// The Virtual ID Card editor offers each device class only the
  /// transports that class has: near-field states exist on iPhone and
  /// nowhere else.
  @MainActor
  internal final class VirtualIDCardDeviceClassUITests: XCTestCase {
    private static let appearTimeout: TimeInterval = 10

    /// Whether the device under test offers near-field states.
    private var offersNearField: Bool {
      UIDevice.current.userInterfaceIdiom == .phone
    }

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

    internal func testDevelopmentMenuPreservesTheBottomBar() {
      let hidden = UITestApp.launch(arguments: ["--hide-diagnostics"])
      let action = hidden.buttons[UITestIdentifiers.verifyDocuments]
      XCTAssertTrue(action.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertFalse(hidden.buttons[UITestIdentifiers.developmentMenu].exists)
      let bottom = action.frame.maxY
      hidden.terminate()

      let app = UITestApp.launch()
      let menu = app.buttons[UITestIdentifiers.developmentMenu]
      XCTAssertTrue(menu.waitForExistence(timeout: Self.appearTimeout))
      let verify = app.buttons[UITestIdentifiers.verifyDocuments]
      XCTAssertTrue(verify.waitForExistence(timeout: Self.appearTimeout))
      let window = app.windows.firstMatch
      XCTAssertLessThan(menu.frame.maxY, window.frame.midY)
      XCTAssertGreaterThan(verify.frame.minY, window.frame.midY)
      XCTAssertEqual(verify.frame.maxY, bottom, accuracy: 1)
      XCTAssertFalse(app.buttons["cardTimingButton"].exists)
      XCTAssertFalse(app.buttons[UITestIdentifiers.diagnosticsButton].exists)
      attachScreenshot(app.screenshot(), named: "Tools-home")
      menu.tap()
      let timing = app.buttons["cardTimingButton"]
      XCTAssertTrue(timing.waitForExistence(timeout: Self.appearTimeout))
      attachScreenshot(app.screenshot(), named: "Tools-menu")
      timing.tap()
      let close = app.buttons["closeDevelopmentReport"]
      XCTAssertTrue(close.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertTrue(app.buttons["Time the Card"].exists)
      close.tap()
      menu.tap()
      app.buttons["developmentErrors"].tap()
      let done = app.buttons["Done"]
      XCTAssertTrue(done.waitForExistence(timeout: Self.appearTimeout))
      done.tap()
      let report = AppDiagnostics.text(from: app)
      XCTAssertFalse(report.hasPrefix("diagnostics unavailable"))
      XCTAssertFalse(report.isEmpty)
      XCTAssertTrue(close.exists)
      close.tap()
      XCTAssertTrue(menu.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertEqual(verify.frame.maxY, bottom, accuracy: 1)
    }

    internal func testVirtualCardEditorLeavesBottomActionsClear() {
      let app = UITestApp.launchVirtualCard()
      let editor = app.buttons[UITestIdentifiers.virtualCardOverlay]
      XCTAssertTrue(editor.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertEqual(editor.label, "DEMO MODE, Virtual ID Card")
      XCTAssertLessThan(editor.frame.maxY, app.windows.firstMatch.frame.midY)
      let verify = app.buttons[UITestIdentifiers.verifyDocuments]
      XCTAssertTrue(verify.isHittable)
      XCTAssertGreaterThan(verify.frame.minY, app.windows.firstMatch.frame.midY)
      attachScreenshot(app.screenshot(), named: "Tools-demo")
      openEditor(in: app)
      applyEditor(in: app)
      XCTAssertTrue(verify.isHittable)
    }

    internal func testOnlySavedIdentityCanBeRemovedFromCardMenu() {
      let scenario = offersNearField ? "registered-nfc" : "activated-reader"
      let app = UITestApp.launch(
        language: "fi",
        arguments: ["--virtual-card", scenario, "--hide-diagnostics", "-AppleLocale", "fi_FI"])

      let identity = app.staticTexts[
        offersNearField ? UITestIdentifiers.identityStatus : UITestIdentifiers.readerCardHolder]
      XCTAssertTrue(identity.waitForExistence(timeout: UITestApp.appearTimeout))
      let removeButton = app.buttons[UITestIdentifiers.forgetCardIdentityButton]
      XCTAssertFalse(removeButton.exists)
      showCardActions(in: app)
      let pins = app.buttons[UITestIdentifiers.pinCodesButton]
      XCTAssertTrue(pins.waitForExistence(timeout: UITestApp.appearTimeout))
      guard offersNearField else {
        XCTAssertFalse(removeButton.exists)
        app.buttons[UITestIdentifiers.cardActions].tap()
        XCTAssertTrue(identity.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertFalse(pins.exists || removeButton.exists)
        return
      }
      XCTAssertTrue(removeButton.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertEqual(removeButton.label, "Poista identiteetti")
      XCTAssertLessThan(pins.frame.maxY, removeButton.frame.minY)
      XCTAssertLessThan(
        removeButton.frame.maxY, app.buttons[UITestIdentifiers.cardActions].frame.minY)
      attachScreenshot(app.screenshot(), named: "Card-remove")
      removeButton.tap()

      let setupActions = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertTrue(
        setupActions.waitForExistence(timeout: UITestApp.appearTimeout),
        "removing the identity did not return to card setup")
      XCTAssertFalse(identity.exists || removeButton.exists)
      XCTAssertFalse(app.buttons[UITestIdentifiers.cardActions].isSelected)
    }

    internal func testIdentityOffersOnlyItsOwnImages() {
      let app = openTravelImages()
      let portrait = app.descendants(matching: .any)["showTravelDocumentPortrait"].firstMatch
      let title = app.staticTexts[
        offersNearField ? UITestIdentifiers.identityStatus : UITestIdentifiers.readerCardHolder]
      let photo = app.buttons["loadTravelDocumentPortrait"]
      let signature = app.buttons["loadTravelDocumentSignature"]
      XCTAssertTrue(portrait.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertFalse(app.buttons["saveTravelDocumentPortrait"].exists)
      XCTAssertFalse(app.buttons["saveTravelDocumentSignature"].exists)
      let mark = app.descendants(matching: .any)["showTravelDocumentSignature"].firstMatch
      XCTAssertTrue(mark.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertFalse(photo.exists)
      XCTAssertFalse(signature.exists)
      XCTAssertTrue(title.exists)
      XCTAssertTrue(portrait.exists)
      XCTAssertEqual(portrait.frame.midX, mark.frame.midX, accuracy: 1)
      XCTAssertLessThan(portrait.frame.midY, mark.frame.midY)
      XCTAssertLessThan(mark.frame.midY, title.frame.midY)
      XCTAssertEqual(mark.frame.midX, title.frame.midX, accuracy: 1)
      let number = app.descendants(matching: .any)["travelDetaildocumentNumber"].firstMatch
      XCTAssertTrue(number.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertFalse(app.descendants(matching: .any)["travelDetaildateOfBirth"].firstMatch.exists)
      XCTAssertFalse(
        app.descendants(matching: .any)["travelDetailpersonalNumber"].firstMatch.exists)
      XCTAssertFalse(app.staticTexts["travelDetailsurname"].exists)
      #if targetEnvironment(simulator)
        if #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge {
          checkTravelLayout(
            app, hinge: hinge, expectedName: "Jane Doe", prefix: "Travel-",
            nameIdentifier: title.identifier)
        }
      #endif
      portrait.tap()
      XCTAssertTrue(
        app.buttons["copyTravelDocumentPortrait"].waitForExistence(timeout: Self.appearTimeout))
      XCTAssertTrue(app.buttons["saveTravelDocumentPortrait"].exists)
      XCTAssertFalse(app.buttons["copyTravelDocumentSignature"].exists)
      XCTAssertFalse(app.buttons["saveTravelDocumentSignature"].exists)
    }

    private func openTravelImages() -> XCUIApplication {
      let scenario = offersNearField ? "registered-nfc" : "activated-reader"
      let app = UITestApp.launch(arguments: ["--virtual-card", scenario, "--hide-diagnostics"])
      let name = app.staticTexts[
        offersNearField ? UITestIdentifiers.identityStatus : UITestIdentifiers.readerCardHolder]
      XCTAssertTrue(name.waitForExistence(timeout: Self.appearTimeout))
      let portrait = app.descendants(matching: .any)["showTravelDocumentPortrait"].firstMatch
      let mark = app.descendants(matching: .any)["showTravelDocumentSignature"].firstMatch
      XCTAssertTrue(portrait.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertTrue(mark.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertFalse(app.buttons["loadTravelDocumentPortrait"].exists)
      XCTAssertFalse(app.buttons["loadTravelDocumentSignature"].exists)
      XCTAssertTrue(
        app.descendants(matching: .any)["travelDetaildocumentNumber"].firstMatch.exists)
      XCTAssertTrue(app.buttons[UITestIdentifiers.cardActions].exists)
      XCTAssertFalse(app.buttons["closeTravelIdentity"].exists)
      XCTAssertLessThan(portrait.frame.midY, mark.frame.midY)
      XCTAssertLessThan(mark.frame.midY, name.frame.midY)
      attachScreenshot(app.screenshot(), named: "Home-images")
      return app
    }

    internal func testIdentityWithoutTravelApplication() {
      let scenario = offersNearField ? "estonian-ready-nfc" : "estonian-ready-reader"
      let app = UITestApp.launch(arguments: ["--virtual-card", scenario, "--hide-diagnostics"])
      let name = app.staticTexts[
        offersNearField ? UITestIdentifiers.identityStatus : UITestIdentifiers.readerCardHolder]
      XCTAssertTrue(name.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertFalse(app.buttons["closeTravelIdentity"].exists)
      XCTAssertFalse(
        app.descendants(matching: .any)["travelDetaildocumentNumber"].firstMatch.exists)
      XCTAssertFalse(app.buttons["readIdentityDetails"].exists)
      XCTAssertFalse(app.buttons["loadTravelDocumentPortrait"].exists)
      XCTAssertFalse(app.buttons["loadTravelDocumentSignature"].exists)
      XCTAssertFalse(app.buttons["saveTravelDocumentPortrait"].exists)
      XCTAssertFalse(app.secureTextFields["travelDocumentCanField"].exists)
      XCTAssertTrue(name.waitForExistence(timeout: Self.appearTimeout))
      // Duo reserves part of the window for system controls.
      let first = app.buttons[UITestIdentifiers.signDocuments]
      let last = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertEqual(name.frame.midX, first.frame.union(last.frame).midX, accuracy: 1)
    }

    internal func testTransportControlsFollowDeviceClass() {
      let app = UITestApp.launchVirtualCard()
      openEditor(in: app)

      let transport = app.descendants(matching: .any)["virtualCardTransport"]
      let accessNumber = app.descendants(matching: .any)["virtualCardCAN"]
      XCTAssertEqual(
        transport.exists,
        offersNearField,
        "transport choice does not match the device class")
      XCTAssertEqual(
        accessNumber.exists,
        offersNearField,
        "CAN entry does not match the device class")

      let identityCached = app.switches["virtualCardIdentityCached"]
      scrollTo(identityCached, in: app)
      XCTAssertTrue(identityCached.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertEqual(
        app.descendants(matching: .any)["virtualCardStoredCAN"].exists,
        offersNearField,
        "stored CAN does not match the device class")
      XCTAssertEqual(
        app.descendants(matching: .any)["virtualCardConnectedCAN"].exists,
        offersNearField,
        "connected CAN does not match the device class")
    }

    internal func testScenarioChoicesFollowDeviceClass() {
      let app = UITestApp.launchVirtualCard()
      openEditor(in: app)

      let scenario = app.descendants(
        matching: .any)[UITestIdentifiers.virtualCardScenario]
      XCTAssertTrue(scenario.waitForExistence(timeout: Self.appearTimeout))
      scenario.tap()
      let reader = app.descendants(
        matching: .any)["virtualCardScenarioOption.activated-reader"]
        .firstMatch
      let nearField = app.descendants(
        matching: .any)["virtualCardScenarioOption.factory-fresh-nfc"].firstMatch
      revealScenario(offersNearField ? nearField : reader, in: app)
      XCTAssertTrue(reader.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertEqual(
        nearField.exists, offersNearField,
        "NFC scenario offer does not match the device class")
      reader.tap()
    }

    internal func testFaultChoicesFollowDeviceClass() {
      let app = UITestApp.launchVirtualCard()
      openEditor(in: app)

      let fault = app.descendants(
        matching: .any)[UITestIdentifiers.virtualCardFault]
      scrollTo(fault, in: app)
      XCTAssertTrue(fault.waitForExistence(timeout: Self.appearTimeout))
      fault.tap()
      let readerFault = app.descendants(
        matching: .any)["virtualCardFaultOption.readerFailsCounterQuery"]
        .firstMatch
      XCTAssertTrue(readerFault.waitForExistence(timeout: Self.appearTimeout))
      XCTAssertEqual(
        app.descendants(
          matching:
            .any)["virtualCardFaultOption.nfcDisconnectBeforeConnection"]
          .firstMatch.exists,
        offersNearField,
        "NFC fault offer does not match the device class")
      readerFault.tap()
    }

  }

#endif

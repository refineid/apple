// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import XCTest

  /// PIN changes, resets and recovery through the visible GUI.
  @MainActor
  internal final class VirtualIDCardPINUITests: XCTestCase {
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

    internal func testCardActionsStayAboveTheSameBar() {
      let app = UITestApp.launch(
        language: "fi",
        arguments: [
          "--virtual-card", "activated-reader", "--hide-diagnostics", "-AppleLocale", "fi_FI",
        ])
      let holder = app.staticTexts[UITestIdentifiers.readerCardHolder]
      XCTAssertTrue(holder.waitForExistence(timeout: UITestApp.appearTimeout))
      let card = app.buttons[UITestIdentifiers.cardActions]
      let pins = app.buttons[UITestIdentifiers.pinCodesButton]
      let remote = app.buttons["RappPairingRow"]
      let sign = app.buttons[UITestIdentifiers.signDocuments]
      let verify = app.buttons[UITestIdentifiers.verifyDocuments]
      let login = app.buttons[UITestIdentifiers.setupAuthenticate]
      XCTAssertTrue(sign.isEnabled && verify.isEnabled && card.isEnabled)
      XCTAssertTrue(login.exists && !login.isEnabled)
      XCTAssertFalse(pins.exists || remote.exists)
      XCTAssertFalse(card.isSelected)
      let frame = card.frame
      attachScreenshot(app.screenshot(), named: "Card-home")

      showCardActions(in: app)
      XCTAssertTrue(pins.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(card.isSelected && pins.isEnabled)
      XCTAssertFalse(holder.exists)
      XCTAssertEqual(pins.label, "Tunnusluvut")
      XCTAssertEqual(remote.label, "Etäkäyttö")
      XCTAssertEqual(remote.isEnabled, UIDevice.current.userInterfaceIdiom == .phone)
      let travel = app.buttons["phoneTravelDocument"]
      XCTAssertTrue(travel.isEnabled)
      XCTAssertEqual(travel.label, "Matkustustiedot")
      XCTAssertLessThan(pins.frame.midY, travel.frame.midY)
      XCTAssertEqual(travel.frame.midX, pins.frame.midX, accuracy: 1)
      XCTAssertFalse(app.buttons["phoneCardMenu"].exists)
      XCTAssertEqual(remote.frame.midX, pins.frame.midX, accuracy: 1)
      XCTAssertLessThan(pins.frame.maxY, card.frame.minY)
      XCTAssertEqual(card.frame, frame)
      XCTAssertTrue(sign.isHittable && verify.isHittable && login.exists)
      attachScreenshot(app.screenshot(), named: "Card-menu")

      card.tap()
      XCTAssertTrue(holder.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(pins.exists || remote.exists)
      XCTAssertEqual(card.frame, frame)
    }

    internal func testRemovingReaderCardClosesCardActions() {
      let app = UITestApp.launchVirtualCard(scenario: "activated-reader")
      showCardActions(in: app)
      let pins = app.buttons[UITestIdentifiers.pinCodesButton]
      XCTAssertTrue(pins.waitForExistence(timeout: UITestApp.appearTimeout))
      openEditor(in: app)
      let present = app.switches["virtualCardPresent"].firstMatch
      scrollTo(present, in: app)
      // SwiftUI exposes the labelled row and the switch inside it separately.
      XCTAssertEqual(present.value as? String, "1")
      let control = present.switches.firstMatch
      XCTAssertTrue(control.waitForExistence(timeout: UITestApp.appearTimeout))
      control.tap()
      let removed = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "value == '0'"), object: present)
      XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: UITestApp.appearTimeout), .completed)
      applyEditor(in: app)
      let card = app.buttons[UITestIdentifiers.cardActions]
      XCTAssertTrue(card.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(card.isEnabled || card.isSelected)
      XCTAssertFalse(pins.exists || app.buttons["RappPairingRow"].exists)
      XCTAssertTrue(app.buttons[UITestIdentifiers.verifyDocuments].isEnabled)
    }

    internal func testChangePIN1RunsThroughGUI() {
      assertCredentialJourney(
        VirtualIDCardUITestSupport.CredentialJourney(
          task: "Change PIN 1",
          fields: [
            ("managementChangePIN1Current", "1234"),
            ("managementChangePIN1New", "9876"),
            ("managementChangePIN1Repeat", "9876"),
          ],
          action: UITestIdentifiers.managementChangePin1,
          outcome: "Basic PIN 1 changed."))
    }

    internal func testChangePIN2RunsThroughGUI() {
      assertCredentialJourney(
        VirtualIDCardUITestSupport.CredentialJourney(
          task: "Change PIN 2",
          fields: [
            ("managementChangePIN2Current", "123456"),
            ("managementChangePIN2New", "987654"),
            ("managementChangePIN2Repeat", "987654"),
          ],
          action: UITestIdentifiers.managementChangePin2,
          outcome: "Signature PIN 2 changed."))
    }

    internal func testResetPIN1RunsThroughGUI() {
      assertCredentialJourney(
        VirtualIDCardUITestSupport.CredentialJourney(
          task: "Reset PIN 1",
          fields: [
            ("managementResetPIN1Puk", "12345678"),
            ("managementResetPIN1New", "9876"),
            ("managementResetPIN1Repeat", "9876"),
          ],
          action: UITestIdentifiers.managementResetPin1,
          outcome: "Basic PIN 1 reset."))
    }

    internal func testResetPIN2RunsThroughGUI() {
      assertCredentialJourney(
        VirtualIDCardUITestSupport.CredentialJourney(
          task: "Reset PIN 2",
          fields: [
            ("managementResetPIN2Puk", "12345678"),
            ("managementResetPIN2New", "987654"),
            ("managementResetPIN2Repeat", "987654"),
          ],
          action: UITestIdentifiers.managementResetPin2,
          outcome: "Signature PIN 2 reset."))
    }

    internal func testRetryCounterEditedInGUISelectsRecovery() {
      let app = UITestApp.launchVirtualCard()
      openEditor(in: app)
      selectMenu(
        identifier: UITestIdentifiers.virtualCardScenario,
        option: "activated-reader",
        in: app,
        optionIdentifier: "virtualCardScenarioOption.activated-reader")
      let stepper = app.steppers[UITestIdentifiers.virtualCardPIN1Attempts]
      scrollTo(stepper, in: app)
      XCTAssertTrue(stepper.waitForExistence(timeout: UITestApp.appearTimeout))
      let decrement = stepper.buttons[UITestIdentifiers.virtualCardPIN1Attempts + "-Decrement"]
      XCTAssertTrue(decrement.exists)
      // The activated reader starts at five. Two still permit a manual PIN.
      for _ in 1..<5 {
        decrement.tap()
      }
      applyEditor(in: app)

      openManagement(in: app)

      XCTAssertTrue(
        app.buttons[UITestIdentifiers.managementResetPin1].firstMatch
          .waitForExistence(timeout: UITestApp.appearTimeout),
        "a PIN 1 retry floor did not select PIN 1 recovery")
    }
  }
#endif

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

    internal func testReaderActivationKeepsFieldsTogether() {
      let app = UITestApp.launch(
        language: "fi",
        arguments: [
          "--virtual-card", "factory-fresh-reader", "--hide-diagnostics", "-AppleLocale", "fi_FI",
        ])
      let activation = app.secureTextFields["managementActivationEntry"]
      XCTAssertTrue(activation.waitForExistence(timeout: UITestApp.appearTimeout))
      let button = app.buttons[UITestIdentifiers.managementActivate]
      XCTAssertTrue(button.exists)
      XCTAssertFalse(button.isEnabled)
      let bar = app.navigationBars["Henkilökortin aktivointi"]
      XCTAssertTrue(bar.exists)
      attachScreenshot(app.screenshot(), named: "Activation-form")
      let heading = app.staticTexts["Aktivointitunnusluku"]
      XCTAssertTrue(heading.isHittable)
      XCTAssertGreaterThanOrEqual(heading.frame.minY, bar.frame.maxY)
      let fields = [
        activation, app.secureTextFields["managementActivationPin1"],
        app.secureTextFields["managementActivationPin1Repeat"],
        app.secureTextFields["managementActivationPin2"],
        app.secureTextFields["managementActivationPin2Repeat"],
      ]
      for field in fields {
        XCTAssertTrue(field.exists)
        XCTAssertEqual(activation.frame.midX, field.frame.midX, accuracy: 1)
      }
      for (first, next) in zip(fields, fields.dropFirst()) {
        XCTAssertLessThan(first.frame.maxY, next.frame.minY)
      }
      if !button.isHittable { app.scrollViews.firstMatch.swipeUp() }
      XCTAssertTrue(app.frame.contains(button.frame))
      XCTAssertGreaterThan(button.frame.minY, bar.frame.maxY)
      XCTAssertFalse(button.isEnabled)
      XCTAssertLessThan(
        app.secureTextFields["managementActivationPin2Repeat"].frame.maxY, button.frame.minY)
    }

    internal func testReaderActivationReopensFromCard() {
      let app = UITestApp.launch(
        language: "fi", arguments: ["--virtual-card", "factory-fresh-reader", "--hide-diagnostics"])
      checkActivationReturn(in: app)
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
      XCTAssertFalse(login.exists)
      XCTAssertLessThan(sign.frame.midX, verify.frame.midX)
      XCTAssertLessThan(verify.frame.midX, card.frame.midX)
      XCTAssertFalse(pins.exists || remote.exists)
      XCTAssertFalse(card.isSelected)
      let frame = card.frame
      attachScreenshot(app.screenshot(), named: "Card-home")

      showCardActions(in: app)
      XCTAssertTrue(pins.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(card.isSelected && pins.isEnabled)
      XCTAssertFalse(app.buttons[UITestIdentifiers.forgetCardIdentityButton].exists)
      XCTAssertFalse(holder.exists)
      XCTAssertEqual(pins.label, "Tunnusluvut")
      XCTAssertEqual(remote.label, "Etäkäyttö")
      XCTAssertEqual(remote.isEnabled, UIDevice.current.userInterfaceIdiom == .phone)
      XCTAssertFalse(app.buttons["phoneTravelDocument"].exists)
      XCTAssertFalse(app.buttons["phoneCardMenu"].exists)
      XCTAssertEqual(remote.frame.midX, pins.frame.midX, accuracy: 1)
      XCTAssertLessThan(pins.frame.maxY, card.frame.minY)
      XCTAssertEqual(card.frame, frame)
      XCTAssertTrue(sign.isHittable && verify.isHittable)
      XCTAssertFalse(login.exists)
      attachScreenshot(app.screenshot(), named: "Card-menu")

      card.tap()
      XCTAssertTrue(holder.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(pins.exists || remote.exists)
      XCTAssertEqual(card.frame, frame)
    }

    internal func testReaderPINsOpenAfterTravelDetails() {
      let app = UITestApp.launch(
        language: "fi",
        arguments: [
          "--virtual-card", "activated-reader", "--hide-diagnostics", "-AppleLocale", "fi_FI",
        ])
      let portrait = app.descendants(matching: .any)["showTravelDocumentPortrait"].firstMatch
      XCTAssertTrue(portrait.waitForExistence(timeout: UITestApp.appearTimeout))
      openManagement(in: app)
      let change = app.buttons["Vaihda PIN 1"]
      let reset = app.buttons["Palauta PIN 2"]
      XCTAssertTrue(change.isSelected)
      XCTAssertTrue(app.secureTextFields["managementChangePIN1Current"].exists)
      XCTAssertFalse(app.buttons[UITestIdentifiers.managementChangePin1].isEnabled)
      XCTAssertFalse(
        app.staticTexts["Ei luettavaa korttia. Liitä kortinlukija ja aseta kortti siihen."].exists)
      XCTAssertTrue(reset.isHittable)
      attachScreenshot(app.screenshot(), named: "Reader-PINs")
      reset.tap()
      XCTAssertTrue(
        app.secureTextFields["managementResetPIN2Puk"].waitForExistence(
          timeout: UITestApp.appearTimeout))
      XCTAssertTrue(reset.isSelected)
      XCTAssertFalse(change.isSelected)
      XCTAssertFalse(app.buttons[UITestIdentifiers.managementResetPin2].isEnabled)
    }

    internal func testReaderDocumentActionsOpenFilesAndReturnToTheCard() {
      let app = UITestApp.launchVirtualCard(scenario: "activated-reader")
      let holder = app.staticTexts[UITestIdentifiers.readerCardHolder]
      XCTAssertTrue(holder.waitForExistence(timeout: UITestApp.appearTimeout))
      for action in [UITestIdentifiers.signDocuments, UITestIdentifiers.verifyDocuments] {
        let button = app.buttons[action]
        XCTAssertTrue(button.isEnabled && button.isHittable)
        button.tap()
        UITestApp.cancelDocumentPicker(in: app)
        XCTAssertTrue(holder.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertTrue(button.isHittable)
        XCTAssertTrue(
          app.descendants(matching: .any)["travelDetaildocumentNumber"].firstMatch.exists)
      }
    }

    internal func testRemovingReaderCardClosesCardActions() {
      let app = UITestApp.launchVirtualCard(scenario: "activated-reader")
      showCardActions(in: app)
      let login = app.buttons[UITestIdentifiers.setupAuthenticate]
      XCTAssertFalse(login.exists)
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
      XCTAssertFalse(card.isSelected)
      XCTAssertEqual(card.isEnabled, UIDevice.current.userInterfaceIdiom == .phone)
      XCTAssertFalse(login.exists)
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

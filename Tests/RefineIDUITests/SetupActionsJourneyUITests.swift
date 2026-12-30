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
    /// Accessibility values reported by the Organization Card switch in Settings.
    private enum CardSetting: String {
      case personal = "0"
      case organization = "1"
    }

    /// Fixed input for the activated NFC scenario on the virtual citizen card.
    private static let virtualCardNumber = "123456"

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
        let app = UITestApp.launch(
          language: "fi", arguments: ["--virtual-card", "activated-nfc", "--hide-diagnostics"])
        let login = app.buttons[UITestIdentifiers.setupAuthenticate]
        XCTAssertTrue(login.waitForExistence(timeout: UITestApp.appearTimeout))
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launchArguments = ["-AppleLanguages", "(en)"]
        settings.launch()
        defer { settings.terminate() }
        openAppSettings(settings)
        let toggle = settings.switches["Organization Card"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: UITestApp.appearTimeout))
        let original = try XCTUnwrap((toggle.value as? String).flatMap(CardSetting.init(rawValue:)))
        defer {
          settings.activate()
          if toggle.exists, toggle.value as? String != original.rawValue {
            setOrganizationCard(original, toggle: toggle)
          }
        }
        if original == .organization { setOrganizationCard(.personal, toggle: toggle) }
        app.activate()
        login.tap()
        let field = app.secureTextFields[UITestIdentifiers.cardAccessNumberField]
        XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
        assertSetupPrompt(in: app, field: field, organization: false)
        attachScreenshot(app.screenshot(), named: "01-personal-setup")
        let reveal = app.buttons["cardAccessNumberReveal"]
        func switchKind(_ selection: CardSetting, withDraft: Bool) {
          if withDraft {
            focusAndType(field, value: String(Self.virtualCardNumber.dropLast()), in: app)
            XCTAssertTrue(reveal.isEnabled)
          }
          settings.activate()
          XCTAssertTrue(toggle.waitForExistence(timeout: UITestApp.appearTimeout))
          setOrganizationCard(selection, toggle: toggle)
          app.activate()
          assertSetupPrompt(in: app, field: field, organization: selection == .organization)
          XCTAssertFalse(reveal.isEnabled)
        }
        switchKind(.organization, withDraft: false)
        attachScreenshot(app.screenshot(), named: "02-organization-setup")
        switchKind(.personal, withDraft: true)
        switchKind(.organization, withDraft: true)
        switchKind(.personal, withDraft: true)
        focusAndType(field, value: Self.virtualCardNumber, in: app)
        XCTAssertTrue(
          app.staticTexts[UITestIdentifiers.identityStatus]
            .waitForExistence(timeout: UITestApp.appearTimeout))
      }

      private func assertSetupPrompt(
        in app: XCUIApplication, field: XCUIElement, organization: Bool
      ) {
        let expected = organization ? "Perustunnusluku 1" : "Kortin pääsykoodi (CAN)"
        XCTAssertTrue(
          field.wait(for: \.placeholderValue, toEqual: expected, timeout: UITestApp.appearTimeout))
        XCTAssertEqual(field.label, expected)
        XCTAssertEqual(app.staticTexts["Organisaatiokortti"].exists, organization)
        XCTAssertEqual(app.buttons[UITestIdentifiers.primeStartButton].exists, organization)
      }

      private func setOrganizationCard(_ selection: CardSetting, toggle: XCUIElement) {
        // Settings exposes the labelled row as a switch. Its child owns the tap.
        let control = toggle.switches.firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: UITestApp.appearTimeout))
        control.tap()
        let changed = XCTNSPredicateExpectation(
          predicate: NSPredicate(format: "value == %@", selection.rawValue),
          object: toggle)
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
        XCTAssertTrue(app.staticTexts["Organization Card"].exists)
        XCTAssertTrue(field.label.contains("PIN 1"))
        app.buttons["Back"].firstMatch.tap()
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
      let menu = app.buttons[UITestIdentifiers.cardActions]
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
      XCTAssertFalse(app.buttons["primeStartButton"].exists)
      XCTAssertTrue(app.buttons["cardAccessNumberReveal"].exists)
      attachScreenshot(app.screenshot(), named: "Travel-access")
      can.tap()
      can.typeText(String(Self.virtualCardNumber.prefix(1)))
      let reveal = app.buttons["cardAccessNumberReveal"]
      XCTAssertTrue(reveal.waitForExistence(timeout: UITestApp.appearTimeout))
      reveal.tap()
      XCTAssertTrue(
        app.textFields["travelDocumentCanField"].waitForExistence(timeout: UITestApp.appearTimeout))
      reveal.tap()
      XCTAssertTrue(can.waitForExistence(timeout: UITestApp.appearTimeout))
      can.tap()
      can.typeText(XCUIKeyboardKey.delete.rawValue)
      can.typeText(Self.virtualCardNumber)
      let photo = app.descendants(matching: .any)["showTravelDocumentPortrait"].firstMatch
      XCTAssertTrue(photo.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.buttons["loadTravelDocumentSignature"].exists)
      let mark = app.descendants(matching: .any)["showTravelDocumentSignature"].firstMatch
      XCTAssertTrue(mark.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.buttons["loadTravelDocumentPortrait"].exists)
      mark.tap()
      XCTAssertTrue(
        app.buttons["copyTravelDocumentSignature"].waitForExistence(
          timeout: UITestApp.appearTimeout))
      XCTAssertTrue(app.buttons["saveTravelDocumentSignature"].exists)
      XCTAssertFalse(app.buttons["saveTravelDocumentPortrait"].exists)
    }

    internal func testSetupActionsRemainDistinctWithLargeText() throws {
      try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
      let app = UITestApp.launch(
        language: "fi",
        arguments: [
          "--virtual-card", "absent", "--hide-diagnostics",
          "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
      let actions = [
        (UITestIdentifiers.signDocuments, "Allekirjoita asiakirja"),
        (UITestIdentifiers.verifyDocuments, "Tarkasta asiakirja"),
        (UITestIdentifiers.setupAuthenticate, "Kirjaudu verkkosivulle"),
        (UITestIdentifiers.cardActions, "Kortti"),
      ]
      var frames: [CGRect] = []
      for (identifier, name) in actions {
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: UITestApp.appearTimeout))
        XCTAssertEqual(button.label, name)
        XCTAssertTrue(button.isHittable)
        let frame = button.frame
        XCTAssertFalse(frames.contains { $0.intersects(frame) })
        frames.append(frame)
      }
      attachScreenshot(app.screenshot(), named: "setup-actions-large-text")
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
      focusAndType(field, value: Self.virtualCardNumber, in: app)
      XCTAssertTrue(
        app.staticTexts[UITestIdentifiers.identityStatus]
          .waitForExistence(timeout: UITestApp.appearTimeout),
        "the hold registered no identity")
      XCTAssertTrue(
        app.buttons[UITestIdentifiers.cardActions].waitForExistence(
          timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.buttons["travelDocumentRow"].exists)
      XCTAssertFalse(app.secureTextFields["travelDocumentCanField"].exists)
    }
  }

#endif

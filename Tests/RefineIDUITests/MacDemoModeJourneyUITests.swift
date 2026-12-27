// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import XCTest

  /// Demonstration mode on the Mac, end to end.
  ///
  /// With no card anywhere, Demo Mode puts a factory-fresh virtual card
  /// in a fictional reader and marks the window, the card editor opens
  /// from the View menu and switches to an activated card with a pending
  /// signing request, and turning the mode off takes the window back to
  /// no card.
  @MainActor
  internal final class MacDemoModeJourneyUITests: XCTestCase {
    private static let signingLabelPosition = CGVector(dx: 0.1, dy: 0.5)
    private static let absentWaitSeconds: TimeInterval = 2

    /// One live window must follow insertion and removal without a relaunch.
    internal func testContactCardReplacesRemoteUseUntilRemoved() {
      let app = UITestApp.launch(arguments: ["--virtual-card", "absent", "--hide-diagnostics"])
      defer { app.terminate() }
      let window = openStatusWindow(app)
      let remote = window.descendants(matching: .any)[UITestIdentifiers.remoteUseSwitch].firstMatch
      let pins = window.buttons[UITestIdentifiers.pinCodesButton].firstMatch
      let documents = window.descendants(matching: .any)["documentDropArea"].firstMatch
      XCTAssertTrue(remote.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(pins.exists)
      XCTAssertFalse(documents.exists)

      selectScenario("activated-reader", in: app)
      XCTAssertTrue(pins.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(documents.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(remote.exists)
      XCTAssertFalse(window.textFields[UITestIdentifiers.pairingCodeField].exists)
      pins.click()
      let management = app.windows[UITestIdentifiers.pinCodesWindow].firstMatch
      XCTAssertTrue(management.waitForExistence(timeout: UITestApp.appearTimeout))
      app.typeKey("w", modifierFlags: .command)

      selectScenario("absent", in: app)
      XCTAssertTrue(remote.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(pins.exists)
      XCTAssertFalse(documents.exists)
      XCTAssertFalse(management.exists)
    }

    /// Losing signing permission or the reader must not discard the holder's files.
    internal func testDocumentPileSurvivesSigningLossAndReturn() {
      let app = UITestApp.launch(arguments: [
        "--virtual-card", "activated-reader", "--seed-document-pile", "--hide-diagnostics",
      ])
      defer { app.terminate() }
      let window = openStatusWindow(app)
      let sign = window.buttons[UITestIdentifiers.signDocument].firstMatch
      let files = ["Agreement.pdf", "Annex one.odt", "Figures.png", "Schedule.csv"]
      func checkFiles() {
        for file in files {
          XCTAssertTrue(window.staticTexts[file].firstMatch.exists, "Missing \(file)")
        }
      }

      XCTAssertTrue(sign.waitForExistence(timeout: UITestApp.appearTimeout))
      checkFiles()
      selectScenario("estonian-initial-pin2-reader", in: app)
      let notice = window.descendants(matching: .any)["pin2ChangeRequiredNotice"].firstMatch
      XCTAssertTrue(notice.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(sign.exists)
      checkFiles()
      selectScenario("absent", in: app)
      let remote = window.descendants(matching: .any)[UITestIdentifiers.remoteUseSwitch].firstMatch
      XCTAssertTrue(remote.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(sign.exists)
      checkFiles()
      selectScenario("activated-reader", in: app)
      XCTAssertTrue(sign.waitForExistence(timeout: UITestApp.appearTimeout))
      checkFiles()
      XCTAssertFalse(app.secureTextFields.firstMatch.exists)
    }

    private func chooseViewCommand(_ title: String, in app: XCUIApplication) {
      let view = app.menuBars.menuBarItems["View"].firstMatch
      view.click()
      let item = view.menuItems[title].firstMatch
      XCTAssertTrue(item.waitForExistence(timeout: UITestApp.appearTimeout))
      item.click()
    }

    private func selectScenario(_ name: String, in app: XCUIApplication) {
      chooseViewCommand("Edit Virtual Card…", in: app)
      let elements = app.descendants(matching: .any)
      let picker = elements[UITestIdentifiers.virtualCardScenario].firstMatch
      XCTAssertTrue(picker.waitForExistence(timeout: UITestApp.appearTimeout))
      picker.click()
      let choice = elements["virtualCardScenarioOption.\(name)"].firstMatch
      XCTAssertTrue(choice.waitForExistence(timeout: UITestApp.appearTimeout))
      choice.click()
      elements[UITestIdentifiers.virtualCardApply].firstMatch.click()
    }

    /// Demo mode on, a document from the editor, and off again.
    internal func testDemoModeShowsCardAndEditorSuppliesDocument() {
      let app = UITestApp.launch()
      defer { app.terminate() }
      app.activate()
      // This journey needs the demo banner, so the debug window also shows its version.
      let window = app.windows.matching(
        NSPredicate(format: "title == 'RefineID' OR title BEGINSWITH 'RefineID - '")
      ).firstMatch
      XCTAssertTrue(window.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(
        app.descendants(matching: .any)[UITestIdentifiers.demoModeNotice].firstMatch
          .waitForExistence(timeout: Self.absentWaitSeconds),
        "a cold window claims demonstration mode")
      chooseViewCommand("Demo Mode", in: app)
      XCTAssertTrue(
        app.descendants(matching: .any)[UITestIdentifiers.demoModeNotice].firstMatch
          .waitForExistence(timeout: UITestApp.appearTimeout),
        "Demo Mode marked no window")
      chooseViewCommand("Edit Virtual Card…", in: app)
      let editor = app.descendants(matching: .any)[UITestIdentifiers.virtualCardEditor].firstMatch
      XCTAssertTrue(
        editor.waitForExistence(timeout: UITestApp.appearTimeout),
        "the card editor did not open")
      let scenario = app.descendants(matching: .any)[UITestIdentifiers.virtualCardScenario]
        .firstMatch
      XCTAssertTrue(
        scenario.waitForExistence(timeout: UITestApp.appearTimeout),
        "no scenario picker in the card editor")
      scenario.click()
      let activatedOption = app.descendants(matching: .any)[
        "virtualCardScenarioOption.activated-reader"
      ].firstMatch
      XCTAssertTrue(activatedOption.waitForExistence(timeout: UITestApp.appearTimeout))
      activatedOption.click()
      let pending = app.buttons[UITestIdentifiers.virtualCardSigningPending].firstMatch
      XCTAssertTrue(pending.waitForExistence(timeout: UITestApp.appearTimeout))
      pending.click()
      if pending.value as? String != "Enabled" {
        pending.coordinate(withNormalizedOffset: Self.signingLabelPosition).click()
      }
      XCTAssertEqual(pending.value as? String, "Enabled")
      app.descendants(matching: .button)[UITestIdentifiers.virtualCardApply].firstMatch.click()
      XCTAssertTrue(
        window.staticTexts["Review document.pdf"].firstMatch.waitForExistence(
          timeout: UITestApp.appearTimeout),
        "the editor supplied no document")
      chooseViewCommand("Demo Mode", in: app)
      XCTAssertFalse(
        app.descendants(matching: .any)[UITestIdentifiers.demoModeNotice].firstMatch
          .waitForExistence(timeout: Self.absentWaitSeconds),
        "Demo Mode stayed on")
    }
  }

#endif

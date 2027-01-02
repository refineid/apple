// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
  import XCTest

  @MainActor
  internal final class MacMvpUITests: XCTestCase {
    /// What VoiceOver reads for the key beside the holder's name.
    private static let pinCodesLabels = [
      "en": "PIN Codes",
      "fi": "PIN-koodit",
      "sv": "PIN-koder",
      "et": "PIN-koodid",
    ]

    /// The languages the app ships, in the order the tests ask for them.
    private static let languages = pinCodesLabels.keys.sorted()

    /// The prefixes a Settings item carries in the app's shipped
    /// languages, ASCII only: matching ignores case and diacritics.
    private static let settingsItemTitles = ["Settings", "Asetukset", "Installningar", "Seaded"]

    /// Matches a Settings item whatever shipped language the app speaks.
    private static let settingsItemPredicate = NSPredicate(
      format:
        "title BEGINSWITH[cd] %@ OR title BEGINSWITH[cd] %@ OR title BEGINSWITH[cd] %@ OR title BEGINSWITH[cd] %@",
      argumentArray: settingsItemTitles
    )

    /// The Signing Service settings tab title in each shipped language.
    private static let signingServiceTabTitles = [
      "en": "Signing Service",
      "fi": "Allekirjoituspalvelu",
      "sv": "Underskriftstj\u{00E4}nst",
      "et": "Allkirjastamisteenus",
    ]

    /// The menu bar lists the Apple menu first, then the application's.
    private static let applicationMenuItemOrdinal = 1

    internal func testEnglishLocalCard() {
      checkLocalCard(language: "en")
    }

    internal func testFinnishLocalCard() {
      checkLocalCard(language: "fi")
    }

    internal func testSwedishLocalCard() {
      checkLocalCard(language: "sv")
    }

    internal func testEstonianLocalCard() {
      checkLocalCard(language: "et")
    }

    #if REFINEID_REMOTE_CARD
      /// Exercise the real status window without submitting a code to a phone.
      internal func testPairingAcceptsTypingAfterTurningOnRemoteUse() {
        let app = UITestApp.launch(language: "fi", arguments: ["--hide-diagnostics"])
        defer { app.terminate() }
        let window = openStatusWindow(app)
        let remote = window.descendants(matching: .any)[UITestIdentifiers.remoteUseSwitch]
          .firstMatch
        XCTAssertTrue(remote.waitForExistence(timeout: UITestApp.appearTimeout))
        let height = window.frame.height
        remote.click()
        let field = window.textFields[UITestIdentifiers.pairingCodeField]
        guard field.waitForExistence(timeout: UITestApp.appearTimeout) else {
          XCTFail("Turning on remote use did not open the code field")
          return
        }
        attachScreenshot(window.screenshot(), named: "pairing-empty")
        XCTAssertEqual(window.frame.height, height)
        app.typeText("7k")
        XCTAssertEqual(field.value as? String, "7K")
        field.click()
        app.typeText("x4")
        XCTAssertEqual(field.value as? String, "7KX4")
        app.typeKey(.delete, modifierFlags: [])
        app.typeText("m9")
        XCTAssertEqual(field.value as? String, "7KXM9")
        attachScreenshot(window.screenshot(), named: "pairing-typed")
      }
    #endif

    internal func testNoCardShowsReaderInstructionAndRemoteSwitch() {
      let app = UITestApp.launch(arguments: [
        "--virtual-card", "absent", "--hide-diagnostics",
      ])
      defer { app.terminate() }
      let window = openStatusWindow(app)
      // The switch is available before the holder chooses to pair.
      let identity = app.descendants(matching: .any)["loginIdentityStatus"].firstMatch
      XCTAssertTrue(identity.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(
        window.staticTexts["Connect a card reader."].waitForExistence(
          timeout: UITestApp.appearTimeout))
      XCTAssertFalse(app.textFields[UITestIdentifiers.pairingCodeField].exists)
      let remote = window.descendants(matching: .any)[UITestIdentifiers.remoteUseSwitch].firstMatch
      XCTAssertTrue(remote.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(remote.isHittable)
      XCTAssertFalse(
        window.toolbars.descendants(matching: .any)[UITestIdentifiers.remoteUseSwitch]
          .firstMatch.exists)
      XCTAssertGreaterThanOrEqual(remote.frame.minX, identity.frame.maxX)
      XCTAssertLessThan(remote.frame.minY, identity.frame.maxY)
      XCTAssertGreaterThan(remote.frame.maxY, identity.frame.minY)
      XCTAssertFalse(
        app.descendants(matching: .button)[UITestIdentifiers.pinCodesButton].firstMatch
          .exists)
      #if FEATURE_DOCUMENT_VERIFICATION
        XCTAssertTrue(app.descendants(matching: .any)["documentDropArea"].firstMatch.exists)
      #else
        XCTAssertFalse(app.descendants(matching: .any)["documentDropArea"].firstMatch.exists)
      #endif
      XCTAssertFalse(app.descendants(matching: .button)["verifyQueuedDocuments"].firstMatch.exists)
      let attachment = XCTAttachment(screenshot: window.screenshot())
      attachment.name = "window-no-card"
      attachment.lifetime = .keepAlways
      add(attachment)
    }

    internal func testSettingsOffersLocalSigningService() {
      for language in Self.languages {
        let app = UITestApp.launch(
          language: language,
          arguments: ["--virtual-card", "absent", "--hide-diagnostics"])
        defer { app.terminate() }
        let applicationMenu = app.menuBars.menuBarItems
          .element(boundBy: Self.applicationMenuItemOrdinal)
        XCTAssertTrue(
          applicationMenu.waitForExistence(timeout: UITestApp.appearTimeout),
          "no application menu in \(language)")
        applicationMenu.click()
        let settings = app.menuItems.matching(Self.settingsItemPredicate).firstMatch
        XCTAssertTrue(settings.exists)
        settings.click()
        #if FEATURE_PDF_STAMP
          let stamp = app.descendants(matching: .any)["stampEnabledToggle"].firstMatch
          XCTAssertTrue(
            stamp.waitForExistence(timeout: UITestApp.appearTimeout),
            "no stamp toggle in \(language)")
          if let tabTitle = Self.signingServiceTabTitles[language] {
            let toolbarTab = app.toolbars.buttons[tabTitle].firstMatch
            let signingServiceTab =
              toolbarTab.waitForExistence(timeout: UITestApp.appearTimeout)
              ? toolbarTab
              : app.radioButtons[tabTitle].firstMatch
            XCTAssertTrue(
              signingServiceTab.waitForExistence(timeout: UITestApp.appearTimeout),
              "no signing service tab in \(language)")
            signingServiceTab.click()
          }
        #endif
        let service = app.descendants(matching: .any)["scsEnabled"].firstMatch
        XCTAssertTrue(
          service.waitForExistence(timeout: UITestApp.appearTimeout),
          "no signing service switch in \(language)")
      }
    }

    private func checkLocalCard(language: String) {
      let app = UITestApp.launch(
        language: language,
        arguments: ["--virtual-card", "activated-reader", "--hide-diagnostics"])
      defer { app.terminate() }
      let window = openStatusWindow(app)
      XCTAssertEqual(window.title, "RefineID")
      let identity = app.descendants(matching: .any)["loginIdentityStatus"].firstMatch
      XCTAssertTrue(identity.waitForExistence(timeout: UITestApp.appearTimeout))
      // A local card suspends remote use.
      XCTAssertFalse(app.textFields[UITestIdentifiers.pairingCodeField].exists)
      XCTAssertFalse(
        window.descendants(matching: .any)[UITestIdentifiers.remoteUseSwitch].firstMatch.exists)
      XCTAssertFalse(app.descendants(matching: .button)["verifyQueuedDocuments"].firstMatch.exists)
      XCTAssertTrue(
        app.descendants(matching: .any)["documentDropArea"].firstMatch.waitForExistence(
          timeout: UITestApp.appearTimeout))
      if language == "en" {
        #if FEATURE_DOCUMENT_VERIFICATION
          XCTAssertTrue(
            window.staticTexts["Drop documents here to sign or verify them."].exists)
        #else
          XCTAssertTrue(window.staticTexts["Drop documents here to sign them."].exists)
        #endif
      }
      // The key beside the holder's name speaks the window language.
      let key = app.descendants(matching: .button)[UITestIdentifiers.pinCodesButton]
        .firstMatch
      XCTAssertTrue(
        key.waitForExistence(timeout: UITestApp.appearTimeout),
        "no key beside the holder's name")
      XCTAssertEqual(key.label, Self.pinCodesLabels[language])
      let attachment = XCTAttachment(screenshot: window.screenshot())
      attachment.name = "window-card-\(language)"
      attachment.lifetime = .keepAlways
      add(attachment)
    }
  }
#endif

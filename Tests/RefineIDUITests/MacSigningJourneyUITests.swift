// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import XCTest

  /// Signing a document on the Mac with the virtual card, end to end.
  ///
  /// A requested signature seeds the pile with the fictional document,
  /// the holder types PIN 2 and signs, the save panel is answered, and
  /// the window names what became of the signature. A wrong PIN 2 is
  /// refused in words with the attempts left, and retrying with the
  /// right one succeeds.
  /// No live card and no pre-placed file: the virtual card holds PIN 2 123456.
  @MainActor
  internal final class MacSigningJourneyUITests: XCTestCase {
    /// The virtual card's PIN 2, and a wrong one of valid shape.
    private static let pin2 = "123456"
    private static let wrongPin2 = "654321"
    private static let panelWaitSeconds: TimeInterval = 2

    /// The launch arguments every signing journey needs.
    private static var signingArguments: [String] {
      ["--virtual-card", "activated-reader", "--open-document-signing", "--hide-diagnostics"]
    }

    /// Signs the requested document and saves it through the panel.
    internal func testSignDocumentWithVirtualCard() {
      let app = UITestApp.launch(arguments: Self.signingArguments)
      defer { app.terminate() }
      let window = openStatusWindow(app)
      confirmSavePanel(
        afterSigningWith: Self.pin2, in: app, window: window)
      XCTAssertFalse(
        window.buttons[UITestIdentifiers.statusAcknowledge].exists,
        "a saved signature should not require an acknowledgement button")
    }

    /// A wrong PIN 2 is refused with the attempts left, and the next explicit
    /// signing attempt with the right one succeeds.
    internal func testWrongPin2RefusesThenRightPin2Signs() {
      let app = UITestApp.launch(arguments: Self.signingArguments)
      defer { app.terminate() }
      let window = openStatusWindow(app)
      signWith(Self.wrongPin2, in: app, window: window)
      XCTAssertTrue(
        speaks("Signature PIN 2 is incorrect.", in: window),
        "no refusal for the wrong PIN 2")
      XCTAssertTrue(
        speaks("4 attempts remaining", in: window),
        "the refusal names no attempts left")
      XCTAssertFalse(
        window.sheets.firstMatch.waitForExistence(timeout: Self.panelWaitSeconds),
        "a refused signature asked where to save")
      XCTAssertFalse(window.buttons[UITestIdentifiers.statusAcknowledge].exists)
      confirmSavePanel(
        afterSigningWith: Self.pin2, in: app, window: window)
    }

    /// Whether the window shows `text` in one of its elements.
    ///
    /// Multi-line outcome texts combine their lines into one element,
    /// so the query spans every type, not just static text.
    private func speaks(_ text: String, in window: XCUIElement) -> Bool {
      window.descendants(matching: .any)
        .containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text))
        .firstMatch
        .waitForExistence(timeout: UITestApp.appearTimeout)
    }

    /// Types `pin2` and presses the window's Sign button.
    private func signWith(
      _ pin2: String, in app: XCUIApplication, window: XCUIElement
    ) {
      let document = window.staticTexts["Review document.pdf"].firstMatch
      XCTAssertTrue(
        document.waitForExistence(timeout: UITestApp.appearTimeout),
        "the requested document never reached the pile")
      let sign = window.buttons[UITestIdentifiers.signDocument].firstMatch
      XCTAssertTrue(sign.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertTrue(sign.isEnabled)
      sign.click()
      let field = app.secureTextFields.firstMatch
      XCTAssertTrue(
        field.waitForExistence(timeout: UITestApp.appearTimeout),
        "Sign did not present a PIN 2 prompt")
      field.click()
      field.typeText(pin2)
      field.typeKey(.return, modifierFlags: [])
    }

    /// Signs with `pin2` and answers the save panel it ends with.
    private func confirmSavePanel(
      afterSigningWith pin2: String, in app: XCUIApplication, window: XCUIElement
    ) {
      signWith(pin2, in: app, window: window)
      let panel = window.sheets.firstMatch
      guard panel.waitForExistence(timeout: UITestApp.appearTimeout) else {
        XCTFail("No save panel after signing")
        return
      }
      let save = panel.buttons["Save"].firstMatch
      guard save.waitForExistence(timeout: UITestApp.appearTimeout) else {
        XCTFail("The save panel has no Save button")
        return
      }
      let files = FileManager.default
      let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
      do {
        try files.createDirectory(atPath: folder, withIntermediateDirectories: false)
      } catch {
        XCTFail("Could not create temporary save destination")
        return
      }
      defer { XCTAssertNoThrow(try files.removeItem(atPath: folder)) }
      app.typeKey("g", modifierFlags: [.command, .shift])
      guard panel.sheets.firstMatch.waitForExistence(timeout: UITestApp.appearTimeout) else {
        XCTFail("Could not choose the temporary directory")
        return
      }
      app.typeText(folder)
      app.typeKey(.return, modifierFlags: [])
      let ready = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "hittable == true AND enabled == true"), object: save)
      guard XCTWaiter.wait(for: [ready], timeout: UITestApp.appearTimeout) == .completed else {
        XCTFail("Could not confirm the save destination")
        return
      }
      save.click()
      assertSaved(in: window)
      let written = XCTNSPredicateExpectation(
        predicate: NSPredicate { _, _ in
          (try? FileManager.default.contentsOfDirectory(atPath: folder).isEmpty) == false
        }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [written], timeout: UITestApp.appearTimeout), .completed)
      let outputs = (try? files.contentsOfDirectory(atPath: folder)) ?? []
      XCTAssertEqual(outputs.count, 1)
      guard let name = outputs.first else { return }
      let output = URL(fileURLWithPath: folder).appendingPathComponent(name)
      XCTAssertEqual(output.pathExtension, "pdf")
      let saved = (try? Data(contentsOf: output)) ?? Data()
      XCTAssertTrue(saved.starts(with: Data("%PDF-".utf8)))
    }

    private func assertSaved(in window: XCUIElement) {
      let savedText = "Signed and saved."
      let outcome = window.descendants(matching: .any).matching(
        NSPredicate(
          format: "label CONTAINS %@ OR value CONTAINS %@ OR title CONTAINS %@",
          savedText, savedText, savedText)
      ).firstMatch
      XCTAssertTrue(outcome.waitForExistence(timeout: UITestApp.appearTimeout))
      XCTAssertFalse(window.staticTexts["Review document.pdf"].exists)
    }
  }

#endif

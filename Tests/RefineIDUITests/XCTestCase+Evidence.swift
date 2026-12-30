// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// Attaching evidence, because a failure that says nothing costs a device
/// round trip.
///
/// Every attachment is `keepAlways`. A result bundle that discarded the
/// captures of a passing run would be no use for the question the holder
/// actually asked -- not "did it pass" but "was it smooth" -- and that
/// question can only be answered by watching the run back.
extension XCTestCase {
  /// Attaches a screenshot under a name that sorts in run order.
  ///
  /// Names are numbered by the caller rather than timestamped: a result
  /// bundle lists attachments alphabetically, and a reader wants them in
  /// the order the run made them.
  internal func attachScreenshot(_ screenshot: XCUIScreenshot, named name: String) {
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// Attaches plain text: a summary, or the app's own diagnostics.
  ///
  /// Nothing passed here may carry a card access number, a PIN, a serial
  /// or a holder name. Sizes, states, counts and typed reasons only.
  internal func attachText(_ text: String, named name: String) {
    let attachment = XCTAttachment(string: text)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  #if os(iOS) && targetEnvironment(simulator)
    #if REFINEID_REMOTE_CARD
      @MainActor
      internal func checkPairingRotation(checkActions: (XCUIApplication) -> Void) {
        let device = XCUIDevice.shared
        let original = device.orientation
        let app = UITestApp.launch(language: "fi", arguments: ["--hide-diagnostics"])
        let pair = app.buttons[UITestIdentifiers.connectRemoteReader]
        XCTAssertTrue(pair.waitForExistence(timeout: UITestApp.appearTimeout))
        var restoreHinge: (() -> Void)?
        if #available(iOS 27.1, *), let hinge = device.hinge {
          let start = hinge.angle
          restoreHinge = { hinge.angle = start }
          hinge.angle = 0
        }
        defer {
          device.orientation = original
          restoreHinge?()
        }
        let verify = app.buttons[UITestIdentifiers.verifyDocuments]
        let controls = [
          UITestIdentifiers.signDocuments, UITestIdentifiers.verifyDocuments,
          UITestIdentifiers.setupAuthenticate, UITestIdentifiers.cardActions,
        ].map { app.buttons[$0] }
        for orientation in [
          UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait,
        ] {
          device.orientation = orientation
          let arranged = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
              MainActor.assumeIsolated {
                let window = app.windows.firstMatch.frame
                return (window.width > window.height) == orientation.isLandscape
                  && pair.isHittable && verify.isHittable && pair.frame.maxY < verify.frame.minY
                  && window.contains(pair.frame)
                  && controls.allSatisfy { button in
                    button.exists && window.contains(button.frame)
                      && button.frame.minY > window.midY
                  }
              }
            }, object: nil)
          XCTAssertEqual(
            XCTWaiter.wait(for: [arranged], timeout: UITestApp.appearTimeout), .completed)
          checkActions(app)
          attachScreenshot(
            XCUIScreen.main.screenshot(), named: orientation.isLandscape ? "Home-wide" : "Home-tall"
          )
        }
        pair.tap()
        checkFocusedPairing(in: app, controls: controls)
      }

      @MainActor
      private func checkFocusedPairing(in app: XCUIApplication, controls: [XCUIElement]) {
        let device = XCUIDevice.shared
        let field = app.textFields[UITestIdentifiers.pairingCodeEntry]
        XCTAssertTrue(field.waitForExistence(timeout: UITestApp.appearTimeout))
        field.typeText("23")
        checkCodeRotation(in: app, field: field, controls: controls, display: "Outer")
        if #available(iOS 27.1, *), let hinge = device.hinge {
          let outerWidth = app.windows.firstMatch.frame.width
          hinge.angle = .pi
          // Wait for the inner window before measuring the new display.
          let opened = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
              MainActor.assumeIsolated {
                let frame = app.windows.firstMatch.frame
                return frame.width > outerWidth && field.isHittable
                  && app.keyboards.firstMatch.exists
              }
            }, object: nil)
          XCTAssertEqual(
            XCTWaiter.wait(for: [opened], timeout: UITestApp.appearTimeout), .completed)
          checkCodeRotation(in: app, field: field, controls: controls, display: "Inner")
        }
      }

      @MainActor
      private func checkCodeRotation(
        in app: XCUIApplication, field: XCUIElement, controls: [XCUIElement], display: String
      ) {
        let heading = app.staticTexts["Yhdistämiskoodi"]
        let keyboard = app.keyboards.firstMatch
        // The unfolded Duo is wider in the same physical upright pose.
        let upright = app.windows.firstMatch.frame
        let wideWhenUpright = upright.width > upright.height
        for orientation in [
          UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait,
        ] {
          XCUIDevice.shared.orientation = orientation
          let arranged = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
              MainActor.assumeIsolated {
                let window = app.windows.firstMatch.frame
                guard keyboard.exists else { return false }
                let bottom = keyboard.frame.minY
                let wide = orientation.isLandscape != wideWhenUpright
                return (window.width > window.height) == wide
                  && field.isHittable && heading.exists && window.contains(heading.frame)
                  && heading.frame.maxY < field.frame.minY && window.contains(field.frame)
                  && controls.allSatisfy { button in
                    button.exists && window.contains(button.frame)
                      && button.frame.minY > field.frame.maxY && button.frame.maxY <= bottom
                  }
              }
            }, object: nil)
          let result = XCTWaiter.wait(for: [arranged], timeout: UITestApp.appearTimeout)
          attachScreenshot(
            XCUIScreen.main.screenshot(), named: "Code-\(display)-\(orientation.rawValue)")
          XCTAssertEqual(result, .completed, "\(display) \(orientation.rawValue)")
          XCTAssertEqual(field.value as? String, "23")
        }
      }
    #endif

    @available(iOS 27.1, *)
    @MainActor
    internal func checkTravelLayout(
      _ app: XCUIApplication,
      hinge: XCUIHinge,
      expectedName: String,
      prefix: String,
      nameIdentifier: String
    ) {
      let start = hinge.angle
      defer { hinge.angle = start }
      let portrait = app.descendants(matching: .any)["showTravelDocumentPortrait"].firstMatch
      let mark = app.descendants(matching: .any)["showTravelDocumentSignature"].firstMatch
      let number = app.descendants(matching: .any)["travelDetaildocumentNumber"].firstMatch
      let name = app.staticTexts[nameIdentifier]
      let halfTurn = CGFloat.pi
      let halfOpen: CGFloat = 0.5
      let rightAngle = halfTurn * halfOpen
      for (pose, angle) in [("open", halfTurn), ("folded", rightAngle), ("closed", 0)] {
        hinge.angle = angle
        let arranged = XCTNSPredicateExpectation(
          predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated {
              guard portrait.exists, mark.exists, name.exists, number.exists else { return false }
              return angle == 0
                ? name.frame.maxY < number.frame.minY
                : portrait.frame.maxX < number.frame.minX
            }
          }, object: nil)
        XCTAssertEqual(
          XCTWaiter.wait(for: [arranged], timeout: UITestApp.appearTimeout), .completed)
        XCTAssertEqual(name.label, expectedName)
        XCTAssertTrue(number.label.contains("SPECIMEN"))
        attachScreenshot(app.screenshot(), named: prefix + pose)
        XCTAssertEqual(portrait.frame.midX, mark.frame.midX, accuracy: 1)
        XCTAssertEqual(name.frame.midX, mark.frame.midX, accuracy: 1)
        XCTAssertLessThan(portrait.frame.midY, mark.frame.midY)
        XCTAssertLessThan(mark.frame.maxY, name.frame.maxY)
        XCTAssertFalse(app.buttons["loadTravelDocumentPortrait"].exists)
        XCTAssertFalse(app.buttons["loadTravelDocumentSignature"].exists)
      }
    }
  #endif
}

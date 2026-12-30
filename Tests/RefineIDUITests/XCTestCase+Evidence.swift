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
    @available(iOS 27.1, *)
    @MainActor
    internal func checkTravelLayout(
      _ app: XCUIApplication, hinge: XCUIHinge, expectedName: String, prefix: String
    ) {
      let start = hinge.angle
      defer { hinge.angle = start }
      let portrait = app.descendants(matching: .any)["showTravelDocumentPortrait"].firstMatch
      let mark = app.descendants(matching: .any)["showTravelDocumentSignature"].firstMatch
      let number = app.descendants(matching: .any)["travelDetaildocumentNumber"].firstMatch
      let name = app.staticTexts["travelIdentityName"]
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

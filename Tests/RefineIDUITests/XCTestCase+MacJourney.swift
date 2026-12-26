// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import XCTest

  /// Open the status window without launching a recent application.
  extension XCTestCase {
    /// The Apple menu can also contain RefineID under Recent Items.
    @MainActor
    internal func openStatusWindow(_ app: XCUIApplication) -> XCUIElement {
      let menus = app.menuBars.menuBarItems
      let window = app.windows["RefineID"].firstMatch
      if window.exists { return window }
      XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: UITestApp.appearTimeout))
      guard
        let windowMenu = menus.allElementsBoundByIndex.dropFirst().first(where: { menu in
          menu.menuItems["RefineID"].firstMatch.exists
        })
      else {
        XCTFail("Missing RefineID window command")
        return window
      }
      windowMenu.click()
      windowMenu.menuItems["RefineID"].firstMatch.click()
      XCTAssertTrue(window.waitForExistence(timeout: UITestApp.appearTimeout))
      return window
    }
  }

#endif

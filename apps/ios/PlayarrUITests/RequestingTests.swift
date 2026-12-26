import XCTest

/// An album added from Search, with and without automatic searches.
final class RequestingTests: XCTestCase {
  override func setUpWithError() throws {
    try skipOnIPad()
    continueAfterFailure = false
  }

  /// A button or text whose label is `label`, whatever its case (the statuses are drawn as badges, in capitals).
  @MainActor private func labelled(_ query: XCUIElementQuery, _ label: String) -> XCUIElement {
    query.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
  }

  @MainActor
  private func addFromSearch(saveOnly: Bool) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-UITests", "-UITestsRequests"]
    if saveOnly { app.launchArguments.append("wishlist") }
    app.launch()

    app.tabBars.buttons["Search"].tap()
    let field = app.searchFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 10))
    field.tap()
    // Search on the keyboard puts it away: the floating search field would cover the results.
    field.typeText("Heligoland\n")

    XCTAssertTrue(app.staticTexts["Not in your library"].waitForExistence(timeout: 10))
    let request = labelled(app.buttons, "Add to wishlist")
    XCTAssertTrue(request.waitForExistence(timeout: 10))
    request.tap()
    return app
  }

  @MainActor
  private func openWishlist(_ app: XCUIApplication) {
    // With Search open the other tabs fold into one button: unfold them, then Library.
    let library = app.tabBars.buttons["Library"]
    if !library.exists { app.buttons["Home"].firstMatch.tap() }
    XCTAssertTrue(library.waitForExistence(timeout: 5))
    library.tap()
    let requests = app.buttons["library-requests"]
    XCTAssertTrue(requests.waitForExistence(timeout: 10))
    requests.tap()
    XCTAssertTrue(app.staticTexts["Heligoland"].waitForExistence(timeout: 10))
  }

  @MainActor
  func testRequestingAnAlbumFromSearch() {
    let app = addFromSearch(saveOnly: false)
    XCTAssertTrue(app.staticTexts["Added to wishlist · “Heligoland”. The library manager is searching for it"].waitForExistence(timeout: 10))
    XCTAssertTrue(labelled(app.staticTexts, "Searching").waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["“Heligoland” is ready to play"].waitForExistence(timeout: 25))
    openWishlist(app)
    let ready = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Ready to play")).firstMatch
    XCTAssertTrue(ready.waitForExistence(timeout: 10))
  }

  @MainActor
  func testSavingAndRemovingAnAlbumWithoutAManager() {
    let app = addFromSearch(saveOnly: true)
    XCTAssertTrue(app.staticTexts["Saved “Heligoland” to your wishlist"].waitForExistence(timeout: 10))
    XCTAssertTrue(labelled(app.staticTexts, "Saved to wishlist").waitForExistence(timeout: 10))
    openWishlist(app)
    let remove = app.buttons["Remove Heligoland from wishlist"]
    XCTAssertTrue(remove.waitForExistence(timeout: 10))
    remove.tap()
    XCTAssertTrue(app.staticTexts["Your wishlist is empty."].waitForExistence(timeout: 10))
    let undo = app.buttons["Undo"]
    XCTAssertTrue(undo.waitForExistence(timeout: 5))
    undo.tap()
    XCTAssertTrue(remove.waitForExistence(timeout: 5))
  }
}

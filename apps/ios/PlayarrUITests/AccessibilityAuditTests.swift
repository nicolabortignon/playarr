import XCTest

/// Xcode's accessibility audit (labels, contrast, hit regions, Dynamic Type, clipped text, traits) on each main
/// screen of the demo library, on the iPhone and on the iPad, and at the largest text size.
final class AccessibilityAuditTests: XCTestCase {
  override func setUpWithError() throws {
    // Every screen's issues are worth seeing in one run.
    continueAfterFailure = true
  }

  /// Every check but the two about text size: at the usual size the audit only predicts how text would grow, and
  /// reported the sidebar's system-drawn rows as not growing; `testTheLargestTextSize` draws the screens at AX5 and
  /// measures it.
  static let screenChecks = XCUIAccessibilityAuditType.all.subtracting([.dynamicType, .textClipped])

  @MainActor
  private func audit(_ app: XCUIApplication, _ screen: String, _ types: XCUIAccessibilityAuditType = screenChecks) throws {
    // Let what just changed settle (a sheet sliding in, the player bar appearing and the page's insets moving with
    // it): the audit reads colours from a screenshot, and text caught mid-move reads as low contrast.
    RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    try XCTContext.runActivity(named: "Audit: \(screen)") { _ in
      try app.performAccessibilityAudit(for: types) { issue in
        // Gone by the time it's looked at (redrawn, or something passing): reported as it was, without asking its gone
        // element anything, which fails the test with no word of what it was.
        if let element = issue.element, !element.exists {
          print("AUDIT [\(screen)] \(issue.compactDescription) {\(issue.detailedDescription)} | element gone")
          return false
        }
        let ignored = AuditExceptions.ignores(issue, in: app)
        if !ignored {
          let e = issue.element
          let keyboard = app.keyboards.firstMatch
          print("AUDIT [\(screen)] \(issue.compactDescription) {\(issue.detailedDescription)} | type=\(e.map { String($0.elementType.rawValue) } ?? "-") label=\(e?.label ?? "-") id=\(e?.identifier ?? "-") frame=\(e?.frame ?? .zero) measured=\(issue.auditType == .contrast ? e.map { String(format: "%.1f", AuditExceptions.measuredContrast(of: $0)) } ?? "-" : "-")\(keyboard.exists ? " keyboard=\(keyboard.frame)" : "")")
        }
        return ignored
      }
    }
  }

  @MainActor
  private func playMezzanine(_ app: XCUIApplication) {
    app.buttons["Play Mezzanine"].tap()
    XCTAssertTrue(app.buttons["Pause Mezzanine"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testPhoneScreens() throws {
    try skipOnIPad()
    let app = XCUIApplication.demo()
    app.launch()
    XCTAssertTrue(app.staticTexts["8 songs across 3 albums, 45 min of music waiting in your library."].waitForExistence(timeout: 10))
    try audit(app, "Home")

    app.tabBars.buttons["Library"].tap()
    try audit(app, "Library")
    app.button(startingWith: "Albums").tap()
    try audit(app, "Albums")
    app.buttons["Mezzanine, Massive Attack · 1998 · 3 of 5"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["LINER NOTES"].waitForExistence(timeout: 5))
    try audit(app, "Album")
    playMezzanine(app)

    app.tabBars.buttons["Library"].tap()
    app.button(startingWith: "Artists").tap()
    app.buttons["Massive Attack, 2 albums · 5 songs"].firstMatch.tap()
    try audit(app, "Artist")

    app.tabBars.buttons["Queue"].tap()
    XCTAssertTrue(app.buttons["Risingson, Massive Attack, 4:58"].waitForExistence(timeout: 5))
    try audit(app, "Queue")

    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["Close now playing"].waitForExistence(timeout: 5))
    try audit(app, "Now Playing")
    app.buttons["Lyrics"].tap()
    XCTAssertTrue(app.buttons["You are my angel"].waitForExistence(timeout: 5))
    try audit(app, "Lyrics")
    app.buttons["Close now playing"].tap()

    app.buttons["Account and settings"].firstMatch.tap()
    app.buttons["Settings"].tap()
    try audit(app, "Settings")
    app.buttons["Playback"].tap()
    try audit(app, "Settings → Playback")
    app.navigationBars.buttons.firstMatch.tap()
    app.buttons["Appearance"].tap()
    try audit(app, "Settings → Appearance")
    app.navigationBars.buttons.firstMatch.tap()
    // Someone invited who never set up, with Copy invite link and New code under them.
    app.buttons["settings.accounts"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Copy Jo’s invite link"].waitForExistence(timeout: 5))
    try audit(app, "Settings → Accounts, with an invite")
    app.navigationBars.buttons.firstMatch.tap()
    // Each source's ⋯.
    app.buttons["settings.sources"].firstMatch.tap()
    XCTAssertTrue(app.buttons["More for “Music”"].waitForExistence(timeout: 5))
    try audit(app, "Settings → Sources")

    // Last: the search tab turns the tab bar into its search field.
    app.tabBars.buttons["Search"].tap()
    try audit(app, "Search")
    // A search made (Return), with what's beyond the library under the results, without Manager; then, the field
    // emptied, the empty page offers it again.
    let field = app.searchFields.firstMatch
    field.tap()
    field.typeText("mass\n")
    XCTAssertTrue(app.staticTexts["Not in your library"].waitForExistence(timeout: 10))
    try audit(app, "Search results")
    field.tap()
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
    XCTAssertTrue(app.buttons["Search for “mass”"].waitForExistence(timeout: 5))
    try audit(app, "Search, with a recent search")
  }

  @MainActor
  func testIPadScreens() throws {
    try XCTSkipUnless(isPad, "iPad only")
    XCUIDevice.shared.orientation = .landscapeLeft
    let app = XCUIApplication.demo()
    app.launch()
    XCTAssertTrue(app.element("sidebar.home").waitForExistence(timeout: 10))
    try audit(app, "Home with the sidebar and player bar")
    app.element("sidebar.albums").tap()
    try audit(app, "Albums")
    app.buttons["Mezzanine, Massive Attack · 1998 · 3 of 5"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["LINER NOTES"].waitForExistence(timeout: 5))
    playMezzanine(app)
    try audit(app, "Album, playing")
    app.element("playerBar.queue").tap()
    XCTAssertTrue(app.element("sideColumn").waitForExistence(timeout: 5))
    try audit(app, "Queue column")
    app.element("playerBar.lyrics").tap()
    try audit(app, "Lyrics column")
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.element("nowPlaying.tracklist").waitForExistence(timeout: 5))
    try audit(app, "Now Playing with the tracklist")
    app.buttons["Close now playing"].tap()
    app.element("sidebar.settings").tap()
    try audit(app, "Settings")
  }

  /// The largest accessibility text size (AX5): nothing essential is cut short, everything grows.
  @MainActor
  func testTheLargestTextSize() throws {
    let app = XCUIApplication.demo(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    app.launch()
    let types: XCUIAccessibilityAuditType = [.dynamicType, .textClipped]
    if isPad {
      XCUIDevice.shared.orientation = .landscapeLeft
      XCTAssertTrue(app.element("sidebar.home").waitForExistence(timeout: 10))
      // The rows are so tall at AX5 that Albums starts below the fold of the sidebar.
      for _ in 0..<4 where !app.element("sidebar.albums").isHittable {
        app.element("sidebar.search").swipeUp(velocity: .slow)
      }
      app.element("sidebar.albums").tap()
    } else {
      XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 10))
      try audit(app, "Home at AX5", types)
      app.tabBars.buttons["Library"].tap()
      app.button(startingWith: "Albums").tap()
    }
    app.buttons["Mezzanine, Massive Attack · 1998 · 3 of 5"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["LINER NOTES"].waitForExistence(timeout: 5))
    playMezzanine(app)
    try audit(app, "Album at AX5", types)
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["Close now playing"].waitForExistence(timeout: 5))
    try audit(app, "Now Playing at AX5", types)
  }

  /// Library → Downloads with phase 7's made-up downloads.
  @MainActor
  func testDownloads() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-UITestsDownloads"]
    app.launch()
    XCTAssertTrue(app.staticTexts["Mezzanine"].waitForExistence(timeout: 10))
    try audit(app, "Downloads")
  }
}

/// Issues the audit reports that aren't the app's to fix. Each says what, where and why; add one only after
/// trying to fix the view, never to get a run green.
enum AuditExceptions {
  /// How far above a bottom bar iOS fades the page into it (the soft scroll edge).
  static let softEdge: CGFloat = 30

  @MainActor
  static func ignores(_ issue: XCUIAccessibilityAuditIssue, in app: XCUIApplication) -> Bool {
    // The tab bar's own labels don't grow with Dynamic Type: iOS shows them in the large content viewer instead
    // (press and hold a tab at the accessibility sizes).
    if issue.auditType == .dynamicType, let label = issue.element?.label, app.tabBars.buttons[label].exists {
      return true
    }
    // The audit reads colours from a screenshot: text scrolled under the glass of the tab bar, the mini player or the
    // player bar is blurred into it, and just above them iOS fades the page into the bar (its soft scroll edge): the
    // artist page's "FROM LISTENBRAINZ" kicker, white at 50 % (5.3:1 on its own), measured 114 → 107 of 128 from top
    // to foot, 4.2:1, in the 30 points over the mini player; the album cards' lines 40 points up are untouched. The
    // same text passes once it's scrolled into view.
    if issue.auditType == .contrast, let frame = issue.element?.frame {
      let bars =
        [app.tabBars.firstMatch]
        + ["playerBar", "miniPlayer"].map { app.descendants(matching: .any).matching(identifier: $0).firstMatch }
      for bar in bars where bar.exists {
        if frame.maxY > bar.frame.minY - softEdge { return true }
      }
    }
    // Contrast reported against SwiftUI's internal nodes with no element and no text (over Liquid Glass and the
    // blurred cover): there's nothing on them to read, and nothing to point a fix at.
    if issue.auditType == .contrast, issue.element == nil || issue.element?.label.isEmpty == true {
      return true
    }
    // The audit sometimes fails text that reads plainly in its own element screenshot (muted white on near-black,
    // about 10:1), a different row each run. Measured from the element's pixels: ignored only when they clear 4.5:1.
    if issue.auditType == .contrast, let element = issue.element, measuredContrast(of: element) >= 4.5 {
      return true
    }
    // The small upper-case labels (`Kicker`, choices, `StatusBadge`) are reported as "partially unsupported" at the
    // largest size though they're drawn at it: caption-sized text at AX5 is about 40 points, a line 48 tall. Tried:
    // letter spacing that scales, none, regular weight, the system's monospaced face; the report stayed. Ignored only
    // for text that measurably grew (44 points or more, from about 13 at the usual size).
    if issue.auditType == .dynamicType, let element = issue.element, element.elementType == .staticText,
      element.frame.height >= 44
    {
      return true
    }
    // Words drawn as part of artwork (`ArtworkText`: a stand-in cover's initials, a mix cover's name) are reported
    // with no element; the card's own label is what VoiceOver reads.
    if issue.auditType == .elementDetection, issue.element == nil {
      return true
    }
    // The navigation bar's back button is the system's: at the accessibility sizes iOS shortens it and offers the
    // large content viewer on a long press.
    if issue.auditType == .textClipped, let label = issue.element?.label, app.navigationBars.buttons[label].exists {
      return true
    }
    // The iPad sidebar scrolls between its title and Settings: at AX5 a row is always half out of sight at one edge,
    // reported as clipped with no element. The same screen passes with the sidebar hidden.
    if issue.auditType == .textClipped, issue.element == nil,
      app.descendants(matching: .any).matching(identifier: "sidebar.settings").firstMatch.isHittable
    {
      return true
    }
    // The system's search field truncates its own placeholder in the iOS 26 tab bar.
    if issue.auditType == .textClipped, issue.element?.elementType == .searchField {
      return true
    }
    // The same field's Clear text button (19 points) is the system's too, drawn inside it.
    if issue.auditType == .hitRegion, let element = issue.element, element.elementType == .button,
      app.searchFields.firstMatch.exists, app.searchFields.firstMatch.frame.insetBy(dx: -2, dy: -2).contains(element.frame)
    {
      return true
    }
    // The keyboard's suggestion bar is the system's: with nothing typed yet, three cells with nothing in them to read,
    // 44 points tall on top of the keys (outside the keyboard's own frame).
    if issue.auditType == .sufficientElementDescription, let frame = issue.element?.frame, app.keyboards.firstMatch.exists {
      let keys = app.keyboards.firstMatch.frame
      if CGRect(x: keys.minX - 1, y: keys.minY - 50, width: keys.width + 2, height: keys.height + 50).contains(frame) { return true }
    }
    return false
  }

  /// The contrast between the text and what's behind it in an element's screenshot: the 98th and 2nd percentiles of
  /// relative luminance (WCAG), so a stray pixel of the edge or the blur doesn't count.
  @MainActor
  static func measuredContrast(of element: XCUIElement) -> Double {
    guard element.exists, let image = element.screenshot().image.cgImage else { return 0 }
    let width = image.width, height = image.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn, width * height > 0 else { return 0 }
    func linear(_ value: UInt8) -> Double {
      let c = Double(value) / 255
      return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    let luminances = stride(from: 0, to: pixels.count, by: 4).map { i in
      0.2126 * linear(pixels[i]) + 0.7152 * linear(pixels[i + 1]) + 0.0722 * linear(pixels[i + 2])
    }.sorted()
    let dark = luminances[luminances.count * 2 / 100], light = luminances[luminances.count * 98 / 100]
    return (light + 0.05) / (dark + 0.05)
  }
}

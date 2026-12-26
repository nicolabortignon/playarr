import XCTest

/// The App Store screenshots in store/screenshots. `make screenshots` (scripts/screenshots.mjs) runs this on
/// simulators of its own, signed in to a local Playarr server that holds only Creative Commons albums, and passes
/// the server, a temporary session and the album to feature as PLAYARR_* variables. Ordinary test runs skip it.
/// Each screenshot is an attachment named like its file ("01-now-playing"); the number is its place on the App
/// Store, not the order it's taken in.
final class StoreScreenshots: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        try XCTSkipUnless(env["PLAYARR_SCREENSHOTS"] == "1", "Taken by make screenshots only")
        continueAfterFailure = false
    }

    @MainActor
    func testStoreScreenshots() throws {
        let app = XCUIApplication()
        // The same debug-only sign-in as OfflineTests. No credentials, password prompts or permissions in the shots.
        app.launchArguments = ["-UITests"]
        app.launchEnvironment = [
            "PLAYARR_UITEST_SERVER": try XCTUnwrap(env["PLAYARR_UITEST_SERVER"]),
            "PLAYARR_UITEST_TOKEN": try XCTUnwrap(env["PLAYARR_UITEST_TOKEN"]),
        ]
        if env["PLAYARR_LANDSCAPE"] == "1" { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launch()

        XCTAssertTrue(app.buttons["Feeling lucky"].firstMatch.waitForExistence(timeout: 30), "Home did not load")
        XCTAssertTrue(app.staticTexts["Jump back in"].waitForExistence(timeout: 15))
        let iPad = UIDevice.current.userInterfaceIdiom == .pad
        if !iPad { shot("02-home") }

        // The albums: the sidebar's Albums on iPad, Library then Albums on iPhone.
        if iPad {
            tab(app, "sidebar.albums")
        } else {
            app.tabBars.buttons["Library"].tap()
            settle(seconds: 2)
            let albums = app.button(startingWith: "Albums")
            XCTAssertTrue(albums.waitForExistence(timeout: 10))
            albums.tap()
        }

        let album = try XCTUnwrap(env["PLAYARR_ALBUM"])
        let cover = app.button(startingWith: album)
        XCTAssertTrue(cover.waitForExistence(timeout: 20), "Albums did not display the featured album")
        shot("05-library")
        cover.tap()
        XCTAssertTrue(app.buttons["Play \(album)"].firstMatch.waitForExistence(timeout: 10))
        shot("03-album")

        app.buttons["Play \(album)"].firstMatch.tap()
        // The phone's mini player and the iPad's player bar both open Now Playing with this button.
        let open = app.buttons["Open now playing"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        // Both the iPad player bar and Now Playing have a Lyrics button.
        let player = app.element("nowPlaying")
        let lyrics = player.buttons["Lyrics"].firstMatch
        XCTAssertTrue(lyrics.waitForExistence(timeout: 10), "Now Playing did not open")
        settle(seconds: 5)
        let position = app.sliders["Seek"].firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 5), "No playback position")
        let elapsed = try XCTUnwrap(position.value as? String)
        XCTAssertFalse(["0:00", "00:00", "0%"].contains(elapsed), "Playback did not advance")
        shot("01-now-playing")

        if iPad {
            app.buttons["Close now playing"].firstMatch.tap()
            let sidebarLyrics = app.element("playerBar.lyrics")
            XCTAssertTrue(sidebarLyrics.waitForExistence(timeout: 5))
            sidebarLyrics.tap()
        } else {
            lyrics.tap()
        }
        XCTAssertTrue(app.staticTexts["LYRICS FROM THE FILE"].firstMatch.waitForExistence(timeout: 10), "Synced lyrics did not load")
        settle(seconds: 3)
        shot("04-lyrics")

        if iPad {
            // Come back with the artwork cached and the player bar active.
            app.element("playerBar.lyrics").tap()
            tab(app, "sidebar.home")
            XCTAssertTrue(app.staticTexts["Jump back in"].waitForExistence(timeout: 10))
            shot("02-home")
        }
    }

    /// A tab or a row on iPhone, a sidebar item (by its identifier) on iPad.
    @MainActor
    private func tab(_ app: XCUIApplication, _ name: String) {
        let button = app.element(name)
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        settle(seconds: 2)
    }

    @MainActor
    private func shot(_ name: String) {
        settle(seconds: 1.5)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Waits for images to load and animations to end.
    private func settle(seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}

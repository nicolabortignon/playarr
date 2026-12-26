import Foundation
import Testing
@testable import PlayarrUI

@Suite struct HelpAndPrivacyTests {
  @Test func helpIsIndependentOfAnyServerOrSignIn() throws {
    let pages: [(HelpAndPrivacySection.Page, String)] = [
      (.privacy, "https://tracklist.me/privacy"),
      (.support, "https://tracklist.me/support"),
      (.deletion, "https://tracklist.me/support#account-deletion"),
      (.credits, "https://tracklist.me/credits"),
    ]
    for (page, destination) in pages {
      let url = try #require(page.url)
      #expect(url.absoluteString == destination)
      #expect(url.query == nil)
    }
  }
}

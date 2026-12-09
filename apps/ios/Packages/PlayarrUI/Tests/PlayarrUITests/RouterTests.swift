import Foundation
import PlayarrAPI
import Testing
@testable import PlayarrUI

@MainActor @Suite struct RouterTests {
  @Test func readsTheWebsPaths() {
    #expect(Route(href: "/albums/70") == .album(70))
    #expect(Route(href: "/artists/7") == .artist(7))
    #expect(Route(href: "/albums") == .albums(.artist))
    #expect(Route(href: "/albums?sort=added") == .albums(.added))
    #expect(Route(href: "/playlists/3") == .playlist(3))
    #expect(Route(href: "/requests") == .requests)
    #expect(Route(href: "/downloads") == .downloads)
    #expect(Route(href: "/mixes/genre-electronic") == .mix("genre-electronic"))
    #expect(Route(href: "/settings/listening?range=2026") == .listeningRange("2026"))
    #expect(Route(href: "/settings/playback") == .settingsPanel(.playback))
    #expect(Route(href: "/settings/analysis") == .settingsPanel(.analysis))
    // The owner's first steps, as the web's addresses for them (FIRST_STEPS).
    #expect(Route(href: "/settings/sources?first") == .firstStep(.music))
    #expect(Route(href: "/settings/accounts?first") == .firstStep(.household))
    #expect(Route(href: "/settings/playback?first") == .settingsPanel(.playback))
    #expect(Route(href: "/nowhere") == nil)
  }

  @Test func aPageOpenedFromACardGrowsFromThatCard() {
    let router = AppRouter()
    var now = ContinuousClock.now
    router.now = { now }
    let pressed = CoverZoom.Source()
    router.open(.album(70), from: pressed)
    #expect(router.paths[.home] == [.album(70)])
    #expect(router.zoom(for: .album(70)) == pressed)
    #expect(router.zoom(for: .album(71)) == nil)
    // A page made later for the same album (a link that pushes it without the router) comes in as any other.
    now += .seconds(2)
    #expect(router.zoom(for: .album(70)) == nil)
    // Opened another way: no card to grow from.
    router.open(.album(70), from: pressed)
    router.open(.album(70))
    #expect(router.zoom(for: .album(70)) == nil)
  }

  @Test func opensPagesOnTheCurrentTab() {
    let router = AppRouter()
    router.select(.library)
    router.open(.artists)
    router.open(.artist(7))
    #expect(router.paths[.library] == [.artists, .artist(7)])
    #expect(router.paths[.home] == nil)
  }

  @Test func pickingTheTabShownGoesBackToItsFirstPage() {
    let router = AppRouter()
    router.open(.album(70))
    router.select(.home)
    #expect(router.paths[.home] == [])
  }

  @Test func pickingSearchPutsTheCursorInItsField() {
    let router = AppRouter()
    router.select(.search)
    #expect(router.focusSearch)
    // Picked again (the field already has it, or it was let go): back to its first page, the cursor in the field.
    router.focusSearch = false
    router.open(.artist(7))
    router.select(.search)
    #expect(router.paths[.search] == [])
    #expect(router.focusSearch)
  }

  @Test func comingBackToAResultOpenedFromSearchLeavesTheCursorOut() {
    let router = AppRouter()
    router.select(.search)
    router.focusSearch = false
    router.open(.artist(7))
    router.select(.home)
    router.select(.search)
    #expect(router.paths[.search] == [.artist(7)])
    #expect(!router.focusSearch)
  }

  @Test func otherTabsLeaveSearchsFieldAlone() {
    let router = AppRouter()
    router.select(.library)
    router.select(.home)
    #expect(!router.focusSearch)
  }

  @Test func searchInTheSidebarPutsTheCursorInItsField() {
    let router = AppRouter()
    router.select(sidebar: .albums)
    #expect(!router.focusSearch)
    router.select(sidebar: .search)
    #expect(router.focusSearch)
  }

  @Test func nowPlayingClosesToGoSomewhere() {
    let router = AppRouter()
    router.nowPlaying = true
    router.open(href: "/albums/70")
    #expect(!router.nowPlaying)
    #expect(router.paths[.home] == [.album(70)])
    router.nowPlaying = true
    router.open(href: "/queue")
    #expect(router.tab == .queue)
    #expect(!router.nowPlaying)
  }

  @Test func searchesFromAnywhere() {
    let router = AppRouter()
    router.open(.findArtist(name: "Ayr", album: nil))
    router.paths[.search] = [.requests]
    router.search("Ayr")
    #expect(router.tab == .search)
    #expect(router.paths[.search] == [])
    #expect(router.searchQuery == "Ayr")
  }
}

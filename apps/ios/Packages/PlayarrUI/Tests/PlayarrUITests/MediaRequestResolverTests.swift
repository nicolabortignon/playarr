import Foundation
import PlayarrAPI
import PlayarrPlayer
import Testing
@testable import PlayarrUI

/// Plan 12's Siri table, row by row, against the demo library (whose search answers by what's typed: asking for
/// "Massive Attack" finds the artist, both their albums and all their songs, so the order of the rules is what picks).
@MainActor @Suite struct MediaRequestResolverTests {
  private func resolve(_ request: MediaRequest, api: FakeAPI = .demoLibrary(), downloads: [PinnedDownload] = [], paused: Bool = false) async throws -> QuickPlay.Choice {
    let session = demoSession(api: api)
    session.player.play(Demo.dummyTracks)
    if paused { session.player.setPlaying(false) }
    return try await MediaRequestResolver(session: session, downloads: { downloads }).resolve(request)
  }

  private func track(_ title: String) -> Track { Demo.tracks.first { $0.title == title }! }

  private var dummyPin: PinnedDownload {
    PinnedDownload(key: PinnedDownload.Key.album(Demo.dummy.id), title: "Dummy", subtitle: "Portishead", href: "/albums/\(Demo.dummy.id)", tracks: Demo.dummyTracks)
  }

  /// The demo's mixes with a mood mix: `kind`, keyed and titled after it.
  private func withMoodMix(_ kind: MixKind, title: String, api: FakeAPI = .demoLibrary()) -> FakeAPI {
    var mood = Demo.mix
    mood.key = kind.rawValue
    mood.kind = kind
    mood.title = title
    api.on(.get, "/api/mixes", [Demo.mix, mood])
    return api
  }

  @Test func nothingNamedIsFeelingLucky() async throws {
    #expect(try await resolve(MediaRequest()) == .feelingLucky)
    #expect(try await resolve(MediaRequest(name: "  ")) == .feelingLucky)
  }

  @Test func nothingNamedWhilePausedResumes() async throws {
    #expect(try await resolve(MediaRequest(), paused: true) == .resume)
    #expect(try await resolve(MediaRequest(shuffle: true), paused: true) == .resume)
    // Something named, or a mood, still plays that.
    #expect(try await resolve(MediaRequest(name: "my favorites"), paused: true) == .favorites(shuffle: false))
    #expect(try await resolve(MediaRequest(moods: ["melancholy"]), paused: true) == .feelingLucky)
  }

  @Test func nothingNamedWithNothingQueuedIsFeelingLucky() async throws {
    let session = demoSession(api: FakeAPI.demoLibrary())
    #expect(try await MediaRequestResolver(session: session, downloads: { [] }).resolve(MediaRequest()) == .feelingLucky)
  }

  @Test func favoritesInOrderOrShuffled() async throws {
    #expect(try await resolve(MediaRequest(name: "my favorites")) == .favorites(shuffle: false))
    #expect(try await resolve(MediaRequest(name: "Favourites", shuffle: true)) == .favorites(shuffle: true))
  }

  @Test func moreLikeThisIsRadio() async throws {
    #expect(try await resolve(MediaRequest(moreLikeThis: true)) == .radioFromCurrent)
  }

  @Test func aMixByNameFirst() async throws {
    let api = FakeAPI.demoLibrary()
    #expect(try await resolve(MediaRequest(name: Demo.mix.title.uppercased()), api: api) == .mix(key: Demo.mix.key, title: Demo.mix.title))
    #expect(try await resolve(MediaRequest(kind: .playlist, name: Demo.mix.title), api: api) == .mix(key: Demo.mix.key, title: Demo.mix.title))
    #expect(!api.calls.contains { $0.path == "/api/search" })
  }

  @Test func aMoodPlaysItsMix() async throws {
    let api = withMoodMix(.chill, title: "Chill")
    #expect(try await resolve(MediaRequest(name: "something relaxing"), api: api) == .mix(key: "chill", title: "Chill"))
    #expect(try await resolve(MediaRequest(moods: ["chill"]), api: api) == .mix(key: "chill", title: "Chill"))
    #expect(try await resolve(MediaRequest(name: "something chill"), api: api) == .mix(key: "chill", title: "Chill"))
    let focus = withMoodMix(.focus, title: "Focus")
    #expect(try await resolve(MediaRequest(name: "music to concentrate"), api: focus) == .mix(key: "focus", title: "Focus"))
    let winddown = withMoodMix(.winddown, title: "Wind down")
    #expect(try await resolve(MediaRequest(name: "something to wind down"), api: winddown) == .mix(key: "winddown", title: "Wind down"))
  }

  /// "Play Focus" is a song when the library has one called that; "Play something to focus" is the mood.
  @Test func aMoodWordAloneLosesToAnExactName() async throws {
    var song = track("Angel")
    song.title = "Focus"
    let api = withMoodMix(.focus, title: "Focus mix")
    api.on(.get, "/api/search", SearchResults(artists: [], albums: [], tracks: [song]))
    #expect(try await resolve(MediaRequest(name: "Focus"), api: api) == .song(song))
    #expect(try await resolve(MediaRequest(name: "something to focus"), api: api) == .mix(key: "focus", title: "Focus mix"))
    // Nothing called that: the mood, before a near match.
    var near = song
    near.title = "Focused"
    api.on(.get, "/api/search", SearchResults(artists: [], albums: [], tracks: [near]))
    #expect(try await resolve(MediaRequest(name: "Focus"), api: api) == .mix(key: "focus", title: "Focus mix"))
  }

  @Test func theKindSaidWins() async throws {
    // "Protection" is an album and a song on it: unsaid, the album wins; said, the kind does.
    #expect(try await resolve(MediaRequest(name: "protection")) == .album(id: Demo.protection.id, title: "Protection", artist: "Massive Attack", shuffle: false))
    #expect(try await resolve(MediaRequest(kind: .song, name: "protection")) == .song(track("Protection")))
    #expect(try await resolve(MediaRequest(kind: .song, name: "protection", artist: "massive attack")) == .song(track("Protection")))
    #expect(try await resolve(MediaRequest(kind: .album, name: "mezzanine", shuffle: true)) == .album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: true))
    // "Massive Attack" finds the artist, their albums and songs: said as an album, the album plays.
    #expect(try await resolve(MediaRequest(kind: .album, name: "massive attack")) == .album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: false))
    #expect(try await resolve(MediaRequest(kind: .artist, name: "portishead")) == .artist(id: Demo.otherArtist.id, name: "Portishead"))
    #expect(try await resolve(MediaRequest(kind: .playlist, name: "late night")) == .playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: false))
  }

  @Test func theArtistSaidNarrowsTheSongs() async {
    await #expect(throws: QuickPlay.Failure.notFound("Protection")) {
      try await resolve(MediaRequest(kind: .song, name: "Protection", artist: "Portishead"))
    }
  }

  @Test func anExactNameGoesArtistAlbumSongPlaylist() async throws {
    #expect(try await resolve(MediaRequest(name: "Massive Attack")) == .artist(id: Demo.artist.id, name: "Massive Attack"))
    #expect(try await resolve(MediaRequest(name: "Dummy")) == .album(id: Demo.dummy.id, title: "Dummy", artist: Demo.dummy.artistName, shuffle: false))
    #expect(try await resolve(MediaRequest(name: "glory box")) == .song(track("Glory Box")))
    #expect(try await resolve(MediaRequest(name: Demo.playlist.name, shuffle: true)) == .playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: true))
  }

  @Test func anExactNameBeatsAnEarlierKindsNearMatch() async throws {
    var band = Demo.otherArtist
    band.id = 9
    band.name = "The Mysterons Band"
    let api = FakeAPI.demoLibrary()
    api.on(.get, "/api/search", SearchResults(artists: [band], albums: [], tracks: [track("Mysterons")]))
    #expect(try await resolve(MediaRequest(name: "Mysterons"), api: api) == .song(track("Mysterons")))
  }

  @Test func elseTheFirstNearMatch() async throws {
    #expect(try await resolve(MediaRequest(name: "massive")) == .artist(id: Demo.artist.id, name: "Massive Attack"))
    #expect(try await resolve(MediaRequest(name: "mezz")) == .album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: false))
    #expect(try await resolve(MediaRequest(name: "sour")) == .song(track("Sour Times")))
  }

  @Test func onlyAnAlbumOrAnArtistNamed() async throws {
    #expect(try await resolve(MediaRequest(album: "Protection")) == .album(id: Demo.protection.id, title: "Protection", artist: "Massive Attack", shuffle: false))
    #expect(try await resolve(MediaRequest(artist: "Portishead")) == .artist(id: Demo.otherArtist.id, name: "Portishead"))
    #expect(try await resolve(MediaRequest(artist: "massive attack", album: "mezzanine")) == .album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: false))
  }

  @Test func nothingFound() async {
    await #expect(throws: QuickPlay.Failure.notFound("Kind of Blue")) { try await resolve(MediaRequest(name: "Kind of Blue")) }
  }

  @Test func outOfReachSearchesTheDownloads() async throws {
    let api = FakeAPI()
    api.fail(.get, "/api/search", with: APIError.offline)
    api.fail(.get, "/api/mixes", with: APIError.offline)
    api.fail(.get, "/api/playlists", with: APIError.offline)
    let pin = dummyPin
    #expect(try await resolve(MediaRequest(name: "dummy"), api: api, downloads: [pin]) == .download(key: pin.key, title: "Dummy", shuffle: false))
    #expect(try await resolve(MediaRequest(album: "Dummy", shuffle: true), api: api, downloads: [pin]) == .download(key: pin.key, title: "Dummy", shuffle: true))
    #expect(try await resolve(MediaRequest(artist: "portishead"), api: api, downloads: [pin]) == .download(key: pin.key, title: "Dummy", shuffle: true))
    await #expect(throws: QuickPlay.Failure.unreachable) { try await resolve(MediaRequest(name: "Mezzanine"), api: api, downloads: [pin]) }
  }

  @Test func aServerErrorStaysOne() async throws {
    let api = FakeAPI.demoLibrary()
    api.fail(.get, "/api/search", status: 500, "The library is being scanned.")
    let pin = dummyPin
    #expect(try await resolve(MediaRequest(name: "dummy"), api: api, downloads: [pin]) == .download(key: pin.key, title: "Dummy", shuffle: false))
    await #expect(throws: QuickPlay.Failure.server("The library is being scanned.")) {
      try await resolve(MediaRequest(name: "Mezzanine"), api: api, downloads: [pin])
    }
  }

  @Test func aMixKeptFromBeforePlaysItsDownloadOutOfReach() async throws {
    let api = FakeAPI.demoLibrary()
    let session = demoSession(api: api)
    await session.mixes.load()
    for path in ["/api/search", "/api/mixes", "/api/mixes/vibes", "/api/playlists"] { api.fail(.get, path, with: APIError.offline) }
    let pin = PinnedDownload(key: PinnedDownload.Key.mix("vibes"), title: "Your vibes", href: "/mixes/vibes", tracks: Demo.protectionTracks)
    let choice = try await MediaRequestResolver(session: session, downloads: { [pin] }).resolve(MediaRequest(name: "your vibes"))
    #expect(choice == .mix(key: "vibes", title: "Your vibes"))
    try await QuickPlay(session: session, downloads: { [pin] }).play(choice)
    #expect(session.player.queue.queue.map(\.title) == Demo.protectionTracks.map(\.title))
  }

  @Test func onlyAnArtistMisheardFindsTheNearest() async throws {
    let api = FakeAPI.demoLibrary()
    api.on(.get, "/api/search", SearchResults(artists: [Demo.otherArtist], albums: [], tracks: [], near: true))
    #expect(try await resolve(MediaRequest(artist: "Portished"), api: api) == .artist(id: Demo.otherArtist.id, name: "Portishead"))
  }

  @Test func theArtistSaidNarrowsTheArtists() async {
    await #expect(throws: QuickPlay.Failure.notFound("attack")) { try await resolve(MediaRequest(name: "attack", artist: "Portishead")) }
  }

  @Test func aMoodWordWithAnArtistIsAName() async throws {
    // "Play Angel by Massive Attack" never plays a mix, even with a mood word in it.
    var song = track("Angel")
    song.title = "Sleep"
    let api = withMoodMix(.winddown, title: "Wind down")
    api.on(.get, "/api/search", SearchResults(artists: [], albums: [], tracks: [song]))
    #expect(try await resolve(MediaRequest(name: "something to sleep", artist: "Massive Attack"), api: api) == .song(song))
  }

  @Test func aMoodWeCantPlayIsFeelingLucky() async throws {
    let api = FakeAPI.demoLibrary()
    // A mood this app doesn't know, and one whose mix this server hasn't made (the demo has no Chill mix).
    #expect(try await resolve(MediaRequest(moods: ["melancholy"]), api: api) == .feelingLucky)
    #expect(try await resolve(MediaRequest(moods: ["chill"]), api: api) == .feelingLucky)
    #expect(!api.calls.contains { $0.path == "/api/search" })
  }

  @Test func aPlaylistNeedsNoSearch() async throws {
    let api = FakeAPI.demoLibrary()
    api.fail(.get, "/api/search", status: 500, "The library is being scanned.")
    #expect(try await resolve(MediaRequest(kind: .playlist, name: "late night"), api: api) == .playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: false))
    await #expect(throws: QuickPlay.Failure.notFound("Road trip")) { try await resolve(MediaRequest(kind: .playlist, name: "Road trip"), api: api) }
    #expect(api.calls(.get, "/api/search").isEmpty)
  }

  @Test func aPlaylistOutOfReach() async throws {
    let api = FakeAPI()
    api.fail(.get, "/api/playlists", with: APIError.offline)
    let pin = PinnedDownload(key: PinnedDownload.Key.playlist(Demo.playlist.id), title: Demo.playlist.name, href: "/playlists/\(Demo.playlist.id)", tracks: Demo.mezzanineTracks)
    #expect(try await resolve(MediaRequest(kind: .playlist, name: "late night"), api: api, downloads: [pin]) == .download(key: pin.key, title: pin.title, shuffle: false))
    await #expect(throws: QuickPlay.Failure.unreachable) { try await resolve(MediaRequest(kind: .playlist, name: "Road trip"), api: api, downloads: [pin]) }
    api.fail(.get, "/api/playlists", status: 500, "The database is locked.")
    await #expect(throws: QuickPlay.Failure.server("The database is locked.")) { try await resolve(MediaRequest(kind: .playlist, name: "Road trip"), api: api) }
  }

  @Test func punctuationAloneNamesNothing() async throws {
    var odd = Demo.mix
    odd.title = "?!"
    let api = FakeAPI.demoLibrary()
    api.on(.get, "/api/mixes", [odd])
    await #expect(throws: QuickPlay.Failure.notFound("…")) { try await resolve(MediaRequest(name: "…"), api: api) }
    #expect(!SpokenName("!!!").matches(SpokenName("?")))
    #expect(SpokenName("Sigur Rós").matches(SpokenName("sigur ros")))
  }

  @Test func namesAreComparedLoosely() {
    #expect(SpokenName("The Beatles") == SpokenName("beatles"))
    #expect(SpokenName("Sigur Rós") == SpokenName("sigur ros"))
    #expect(SpokenName("AC/DC") == SpokenName("ac dc"))
    #expect(SpokenName("The The") == SpokenName("the the"))
    #expect(SpokenName("The") != SpokenName(""))
    #expect(SpokenName("wind down tonight").contains(SpokenName("Wind Down")))
    #expect(!SpokenName("winddown").contains(SpokenName("wind down")))
  }

  /// "Add this to Sunday kitchen": the playlist said, among those Siri may add to, compared loosely.
  @Test func aPlaylistByItsSpokenName() {
    let kitchen = Listening.summary(Listening.playlist(7, "The Sunday Kitchen!"))
    let road = Listening.summary(Listening.playlist(5, "Road trip"))
    let odd = Listening.summary(Listening.playlist(9, "?!"))
    let playlists = [road, kitchen, odd]
    #expect(MediaRequestResolver.playlist(named: "sunday kitchen", in: playlists) == kitchen)
    #expect(MediaRequestResolver.playlist(named: "ROAD TRIP", in: playlists) == road)
    #expect(MediaRequestResolver.playlist(named: "Road", in: playlists) == nil)
    #expect(MediaRequestResolver.playlist(named: "…", in: playlists) == nil)
    #expect(MediaRequestResolver.playlist(named: "Road trip", in: []) == nil)
  }

  /// "Add this to my favorites": Siri may hear Favorites as a playlist's name.
  @Test func favoritesByTheirSpokenNames() {
    #expect(MediaRequestResolver.namesFavorites("My Favorites"))
    #expect(MediaRequestResolver.namesFavorites("favourites"))
    #expect(MediaRequestResolver.namesFavorites("liked songs"))
    #expect(!MediaRequestResolver.namesFavorites("Road trip"))
    #expect(!MediaRequestResolver.namesFavorites("favorites mix"))
    #expect(!MediaRequestResolver.namesFavorites(""))
  }
}

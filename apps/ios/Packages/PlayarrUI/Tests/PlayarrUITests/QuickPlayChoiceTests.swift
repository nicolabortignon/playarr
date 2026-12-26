import Foundation
import PlayarrAPI
import PlayarrPlayer
import Testing
@testable import PlayarrUI

@MainActor @Suite struct QuickPlayChoiceTests {
  @Test func playsAnAlbumAPlaylistAndAnArtistShuffled() async throws {
    let api = FakeAPI.demoLibrary()
    api.on(.get, "/api/playlists/\(Demo.playlist.id)", Listening.playlist(Demo.playlist.id, Demo.playlist.name, items: Listening.three))
    let session = demoSession(api: api)
    let quick = QuickPlay(session: session)

    try await quick.play(.album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: false))
    #expect(session.player.queue.queue.map(\.title) == Demo.mezzanineTracks.map(\.title))
    #expect(!session.player.queue.shuffle)
    #expect(session.player.queue.source == PlaySource(label: "Mezzanine", href: "/albums/\(Demo.mezzanine.id)"))

    try await quick.play(.artist(id: Demo.artist.id, name: Demo.artist.name))
    #expect(Set(session.player.queue.queue.map(\.title)) == Set((Demo.mezzanineTracks + Demo.protectionTracks).map(\.title)))
    #expect(session.player.queue.shuffle)
    #expect(session.player.queue.source == PlaySource(label: Demo.artist.name, href: "/artists/\(Demo.artist.id)"))

    try await quick.play(.playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: false))
    #expect(session.player.queue.queue.map(\.title) == ["Angel", "Risingson", "Inertia Creeps"])
    #expect(session.player.queue.source == PlaySource(label: Demo.playlist.name, href: "/playlists/\(Demo.playlist.id)"))
  }

  @Test func aSongPlaysThenItsRadio() async throws {
    let api = FakeAPI.demoLibrary()
    api.on(.post, "/api/radio", Demo.protectionTracks)
    let session = demoSession(api: api)
    let angel = Demo.mezzanineTracks[0]
    try await QuickPlay(session: session).play(.song(angel))
    #expect(session.player.queue.currentTrack == angel)
    #expect(session.player.queue.queue.map(\.title) == ["Angel", "Protection", "Karmacoma"])
    #expect(session.player.queue.source?.label == "\(angel.title) radio")
  }

  @Test func radioFromTheSongPlaying() async throws {
    let api = FakeAPI.demoLibrary()
    api.on(.post, "/api/radio", Demo.protectionTracks)
    let session = demoSession(api: api)
    session.player.play(Demo.dummyTracks)
    try await QuickPlay(session: session).play(.radioFromCurrent)
    #expect(session.player.queue.source?.label == "Mysterons radio")
  }

  @Test func favoritesInOrderOrShuffledAndResume() async throws {
    let session = demoSession()
    try await QuickPlay(session: session).play(.favorites(shuffle: false))
    #expect(!session.player.queue.shuffle)
    #expect(session.player.queue.source == PlaySource(label: "Favorites", href: "/favorites"))
    try await QuickPlay(session: session).play(.favorites(shuffle: true))
    #expect(session.player.queue.shuffle)
    session.player.setPlaying(false)
    try await QuickPlay(session: session).play(.resume)
    #expect(session.player.queue.playing)
  }

  @Test func feelingLuckyAndAMix() async throws {
    let api = FakeAPI.demoLibrary()
    api.on(.get, "/api/mixes/vibes", Listening.mix(tracks: Demo.dummyTracks))
    let session = demoSession(api: api)
    try await QuickPlay(session: session).play(.feelingLucky)
    #expect(session.player.queue.source == PlaySource(label: "Feeling lucky · Evening: warm", href: "/"))
    try await QuickPlay(session: session).play(.mix(key: "vibes", title: "Your vibes"))
    #expect(session.player.queue.queue.map(\.title) == Demo.dummyTracks.map(\.title))
    #expect(session.player.queue.source == PlaySource(label: "Your vibes", href: "/mixes/vibes"))
  }

  @Test func aDownloadPlaysItsKeptSongs() async throws {
    let session = demoSession()
    let pin = PinnedDownload(
      key: PinnedDownload.Key.album(Demo.dummy.id), title: "Dummy", href: "/albums/\(Demo.dummy.id)", tracks: Demo.dummyTracks)
    try await QuickPlay(session: session, downloads: { [pin] }).play(.download(key: pin.key, title: "Dummy", shuffle: false))
    #expect(session.player.queue.queue.map(\.title) == Demo.dummyTracks.map(\.title))
    #expect(session.player.queue.source == PlaySource(label: "Dummy", href: pin.href))
  }

  @Test func saysWhyItCant() async {
    let api = FakeAPI.demoLibrary()
    api.on(.get, "/api/playlists/5", Listening.playlist(5, "Road trip", items: [Listening.item(1, nil)]))
    let session = demoSession(api: api)
    await #expect(throws: QuickPlay.Failure.signedOut) { try await QuickPlay(session: nil).play(.favorites(shuffle: true)) }
    await #expect(throws: QuickPlay.Failure.nothingPlaying) { try await QuickPlay(session: session).play(.resume) }
    await #expect(throws: QuickPlay.Failure.nothingPlaying) { try await QuickPlay(session: session).play(.radioFromCurrent) }
    await #expect(throws: QuickPlay.Failure.notDownloaded) {
      try await QuickPlay(session: session, downloads: { [] }).play(.download(key: "album:9", title: "Gone", shuffle: false))
    }
    await #expect(throws: QuickPlay.Failure.notFound("Road trip")) {
      try await QuickPlay(session: session).play(.playlist(id: 5, name: "Road trip", shuffle: false))
    }
    api.fail(.get, "/api/artists/7/tracks", status: 500, "Manager is down")
    await #expect(throws: QuickPlay.Failure.server("Manager is down")) {
      try await QuickPlay(session: session).play(.artist(id: 7, name: "Massive Attack"))
    }
  }

  @Test func aRadioThatCantStartSaysWhy() async {
    let api = FakeAPI.demoLibrary()
    api.fail(.post, "/api/radio", status: 500, "Manager is down")
    let session = demoSession(api: api)
    let angel = Demo.mezzanineTracks[0]
    await #expect(throws: QuickPlay.Failure.server("Manager is down")) { try await QuickPlay(session: session).play(.song(angel)) }
    #expect(session.player.queue.currentTrack == nil)
    session.player.play(Demo.dummyTracks)
    await #expect(throws: QuickPlay.Failure.server("Manager is down")) { try await QuickPlay(session: session).play(.radioFromCurrent) }
    #expect(session.player.queue.currentTrack?.title == "Mysterons")
    #expect(session.player.notice == nil)

    // The app's own Start radio still tells it as the player's notice.
    await session.actions.startRadio(angel)
    #expect(session.player.notice?.text == "Couldn’t start a radio: Manager is down")
  }

  @Test func offlineIsUnreachable() async {
    let api = FakeAPI.demoLibrary()
    api.fail(.post, "/api/radio", with: APIError.offline)
    api.fail(.get, "/api/albums/\(Demo.mezzanine.id)", with: APIError.offline)
    let session = demoSession(api: api)
    await #expect(throws: QuickPlay.Failure.unreachable) { try await QuickPlay(session: session).play(.song(Demo.mezzanineTracks[0])) }
    await #expect(throws: QuickPlay.Failure.unreachable) {
      try await QuickPlay(session: session).play(.album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: false))
    }
  }

  @Test func outOfReachADownloadStandsIn() async throws {
    let api = FakeAPI.demoLibrary()
    api.fail(.get, "/api/mixes/vibes", with: APIError.offline)
    api.fail(.get, "/api/albums/\(Demo.dummy.id)", with: APIError.offline)
    api.fail(.get, "/api/playlists/\(Demo.playlist.id)", with: APIError.offline)
    api.fail(.get, "/api/favorites", with: APIError.offline)
    let session = demoSession(api: api)
    let mix = PinnedDownload(key: PinnedDownload.Key.mix("vibes"), title: "Your vibes", href: "/mixes/vibes", tracks: Demo.protectionTracks)
    let album = PinnedDownload(key: PinnedDownload.Key.album(Demo.dummy.id), title: "Dummy", href: "/albums/\(Demo.dummy.id)", tracks: Demo.dummyTracks)
    let playlist = PinnedDownload(key: PinnedDownload.Key.playlist(Demo.playlist.id), title: Demo.playlist.name, href: "/playlists/\(Demo.playlist.id)", tracks: Demo.mezzanineTracks)
    let favorites = PinnedDownload(key: PinnedDownload.Key.favorites, title: "Favorites", href: "/favorites", tracks: [Demo.mezzanineTracks[1]])
    let quick = QuickPlay(session: session, downloads: { [mix, album, playlist, favorites] })

    try await quick.play(.mix(key: "vibes", title: "Your vibes"))
    #expect(session.player.queue.queue.map(\.title) == Demo.protectionTracks.map(\.title))
    #expect(session.player.queue.source == PlaySource(label: "Your vibes", href: "/mixes/vibes"))
    #expect(!session.player.queue.shuffle)

    try await quick.play(.album(id: Demo.dummy.id, title: "Dummy", artist: "Portishead", shuffle: true))
    #expect(Set(session.player.queue.queue.map(\.title)) == Set(Demo.dummyTracks.map(\.title)))
    #expect(session.player.queue.source == PlaySource(label: "Dummy", href: album.href))
    #expect(session.player.queue.shuffle)

    try await quick.play(.playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: false))
    #expect(session.player.queue.queue.map(\.title) == Demo.mezzanineTracks.map(\.title))
    #expect(!session.player.queue.shuffle)

    try await quick.play(.favorites(shuffle: false))
    #expect(session.player.queue.queue.map(\.title) == ["Risingson"])
  }

  @Test func outOfReachWithNothingDownloaded() async {
    let api = FakeAPI.demoLibrary()
    api.fail(.get, "/api/mixes/vibes", with: APIError.offline)
    api.fail(.get, "/api/albums/\(Demo.dummy.id)", with: APIError.offline)
    let session = demoSession(api: api)
    // Another album downloaded, and this one downloaded with no songs left: neither stands in.
    let other = PinnedDownload(key: PinnedDownload.Key.album(Demo.mezzanine.id), title: "Mezzanine", href: "/albums/\(Demo.mezzanine.id)", tracks: Demo.mezzanineTracks)
    let empty = PinnedDownload(key: PinnedDownload.Key.album(Demo.dummy.id), title: "Dummy", href: "/albums/\(Demo.dummy.id)", tracks: [])
    let quick = QuickPlay(session: session, downloads: { [other, empty] })
    await #expect(throws: QuickPlay.Failure.unreachable) { try await quick.play(.mix(key: "vibes", title: "Your vibes")) }
    await #expect(throws: QuickPlay.Failure.unreachable) {
      try await quick.play(.album(id: Demo.dummy.id, title: "Dummy", artist: "Portishead", shuffle: false))
    }
    // A server that answers with an error doesn't fall back.
    api.fail(.get, "/api/albums/\(Demo.mezzanine.id)", status: 500, "Manager is down")
    await #expect(throws: QuickPlay.Failure.server("Manager is down")) {
      try await quick.play(.album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: false))
    }
  }

  @Test func nothingToPlay() async {
    let api = FakeAPI.demoLibrary()
    api.on(.get, "/api/artists/7/tracks", [Track]())
    let session = demoSession(api: api)
    await #expect(throws: QuickPlay.Failure.notFound("Massive Attack")) {
      try await QuickPlay(session: session).play(.artist(id: 7, name: "Massive Attack"))
    }
    let empty = PinnedDownload(key: PinnedDownload.Key.album(Demo.dummy.id), title: "Dummy", href: "/albums/\(Demo.dummy.id)", tracks: [])
    await #expect(throws: QuickPlay.Failure.notDownloaded) {
      try await QuickPlay(session: session, downloads: { [empty] }).play(.download(key: empty.key, title: "Dummy", shuffle: false))
    }
  }

  @Test func failuresSpeak() {
    #expect(QuickPlay.Failure.notDownloaded.errorDescription == "Not downloaded on this device.")
    #expect(QuickPlay.Failure.notFound("Mezzanine").errorDescription == "Couldn’t find Mezzanine in your library.")
    #expect(QuickPlay.Failure.unreachable.errorDescription == "Can’t reach your server.")
  }

  @Test func spokenTitles() {
    let album = QuickPlay.Choice.album(id: 1, title: "Mezzanine", artist: "Massive Attack", shuffle: false).spoken
    #expect(album.title == "Mezzanine" && album.artist == "Massive Attack")
    let song = QuickPlay.Choice.song(Demo.mezzanineTracks[0]).spoken
    #expect(song.title == "Angel" && song.artist == "Massive Attack")
    #expect(QuickPlay.Choice.feelingLucky.spoken.title == "Feeling lucky")
    #expect(QuickPlay.Choice.favorites(shuffle: true).spoken.title == "Favorites")
    #expect(QuickPlay.Choice.download(key: "album:80", title: "Dummy", shuffle: false).spoken.artist == nil)
  }
}

# Plan 12 Implementation: CarPlay and Siri

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (or subagent-driven-development) to implement this plan task-by-task.

**Goal:** Phases 1 and 2 of [Plan 12](2026-12-08-12-carplay-and-siri.md): Siri media requests ("Play Mezzanine on Playarr", "I like this song", "Add this to Sunday kitchen") and the CarPlay screens with Now Playing, all built and unit-tested without the CarPlay entitlement.

**Architecture:** Everything that decides lives in `PlayarrUI` as plain values tested with `swift test` on the Mac: `QuickPlay.Choice` (something to play) and `QuickPlay.play(_:)`; `MediaRequest` and `MediaRequestResolver` (what Siri heard → a choice); `SiriNames` (the names Siri should know); `CarCatalog` (what each CarPlay screen shows) and `CarLibrary` (fetches what it needs through the session's caches). The app target holds only what needs iOS frameworks: the SiriKit handlers (`Playarr/Siri/`) and the CarPlay scene and templates (`Playarr/CarPlay/`), both reaching the app's `AppModel` through `AppModelHolder`.

**Tech stack:** Swift 6, SwiftUI, SiriKit Media intents (`Intents`), CarPlay templates (`CarPlay`), Swift Testing.

**Read first:** [docs/ios/conventions.md](../ios/conventions.md) (indentation, tests, commits), [docs/ios/README.md](../ios/README.md) §5 (App Intents and widgets).

## Changes from the design

- **Artists in the car are A to Z**, not "most heard first": the server has no per-artist play count the app can ask for. The car's list stops at its limit; Siri reaches the rest.
- **`CarController` lives in the app target** (`Playarr/CarPlay/`), not `PlayarrUI`: the packages build for macOS too, which has no CarPlay. The pure `CarCatalog` and `CarLibrary` stay in `PlayarrUI/Car/`.
- **Siri's authorization** is asked once, the first time an account's session opens (`INPreferences.requestSiriAuthorization` when `.notDetermined`), with an `NSSiriUsageDescription`.

## Commands

- Package tests (quick, no simulator), from `apps/ios`: `make test-packages`, or one package: `cd Packages/PlayarrUI && swift test --disable-sandbox --filter <SuiteName>`.
- Build the app for the simulator: `make -C apps/ios build` (runs the design check first).
- Script tests: `make -C apps/ios test-scripts`.
- Swift and Xcode commands need the shell's sandbox off (`dangerouslyDisableSandbox`).
- Commit on `main` with the history's style (plain English, no `feat:`), and the `Co-Authored-By` line. The pre-commit hook raises the version. Push at the end of each phase (unsandboxed); a push that changes `apps/ios` sends a TestFlight build.

---

## Phase 1: Siri media

### Task 1: `QuickPlay.Choice` and `QuickPlay.play(_:)`

Everything Siri and the car can start, as one value, played through `QuickPlay` so failures speak the same text.

**Files:**
- Create: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Actions/QuickPlay+Choice.swift`
- Modify: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Actions/QuickPlay.swift` (new `Failure` cases; `playFavorites(shuffle:)`)
- Test: `apps/ios/Packages/PlayarrUI/Tests/PlayarrUITests/QuickPlayChoiceTests.swift`

**Step 1: Write the failing tests**

```swift
import Foundation
import PlayarrAPI
import PlayarrPlayer
import Testing
@testable import PlayarrUI

@MainActor @Suite struct QuickPlayChoiceTests {
  @Test func playsAnAlbumAPlaylistAndAnArtistShuffled() async throws {
    let api = FakeAPI.demoLibrary()
    api.on(.get, "/api/artists/\(Demo.artist.id)/tracks", Demo.mezzanineTracks + Demo.protectionTracks)
    let session = demoSession(api: api)
    let quick = QuickPlay(session: session)

    try await quick.play(.album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: false))
    #expect(session.player.queue.queue.map(\.title) == Demo.mezzanineTracks.map(\.title))
    #expect(session.player.queue.source == PlaySource(label: "Mezzanine", href: "/albums/\(Demo.mezzanine.id)"))

    try await quick.play(.artist(id: Demo.artist.id, name: Demo.artist.name))
    #expect(session.player.queue.shuffled)
    #expect(session.player.queue.source == PlaySource(label: Demo.artist.name, href: "/artists/\(Demo.artist.id)"))

    try await quick.play(.playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: false))
    #expect(session.player.queue.source?.href == "/playlists/\(Demo.playlist.id)")
  }

  @Test func aSongPlaysThenItsRadio() async throws {
    let api = FakeAPI.demoLibrary()
    api.on(.post, "/api/radio", Demo.protectionTracks)
    let session = demoSession(api: api)
    let teardrop = Demo.mezzanineTracks[0]
    try await QuickPlay(session: session).play(.song(teardrop))
    #expect(session.player.queue.currentTrack == teardrop)
    #expect(session.player.queue.source?.label == "\(teardrop.title) radio")
  }

  @Test func favoritesShuffledAndResume() async throws {
    let session = demoSession()
    try await QuickPlay(session: session).play(.favorites(shuffle: true))
    #expect(session.player.queue.shuffled)
    session.player.setPlaying(false)
    try await QuickPlay(session: session).play(.resume)
    #expect(session.player.queue.playing)
  }

  @Test func aDownloadPlaysItsKeptSongs() async throws {
    let session = demoSession()
    let pin = PinnedDownload(key: PinnedDownload.Key.album(Demo.dummy.id), title: "Dummy", href: "/albums/\(Demo.dummy.id)", tracks: Demo.dummyTracks)
    try await QuickPlay(session: session, downloads: { [pin] }).play(.download(key: pin.key, title: "Dummy", shuffle: false))
    #expect(session.player.queue.queue.map(\.title) == Demo.dummyTracks.map(\.title))
    #expect(session.player.queue.source == PlaySource(label: "Dummy", href: pin.href))
  }

  @Test func saysWhyItCant() async {
    let session = demoSession()
    await #expect(throws: QuickPlay.Failure.nothingPlaying) { try await QuickPlay(session: session).play(.resume) }
    await #expect(throws: QuickPlay.Failure.notDownloaded) {
      try await QuickPlay(session: session, downloads: { [] }).play(.download(key: "album:9", title: "Gone", shuffle: false))
    }
  }

  @Test func spokenTitles() {
    #expect(QuickPlay.Choice.album(id: 1, title: "Mezzanine", artist: "Massive Attack", shuffle: false).spoken == ("Mezzanine", "Massive Attack"))
    #expect(QuickPlay.Choice.feelingLucky.spoken.title == "Feeling lucky")
  }
}
```

Check `QueueState` for the real names of "shuffled" and "playing" (`grep -n "public var\|public private" Packages/PlayarrPlayer/Sources/PlayarrPlayer/QueueState.swift`) and adjust the expectations; the demo routes (`Demo.routes`) may already answer `/api/artists/:id/tracks` and `/api/radio`.

**Step 2: Run them, expect a compile failure**

`cd apps/ios/Packages/PlayarrUI && swift test --disable-sandbox --filter QuickPlayChoiceTests` → fails: `Choice` doesn't exist.

**Step 3: Implement**

In `QuickPlay.swift`:
- Add `Failure` cases `notDownloaded` ("Not downloaded on this device."), `notFound(String)` ("Couldn't find \(name) in your library."), `unreachable` ("Can't reach your server.").
- Add a stored `let downloads: @MainActor () -> [PinnedDownload]` and an `init(session:downloads:)` whose default reads `session?.player.downloads.downloads ?? []`; keep `init(session:)` working.
- `playFavorites(shuffle: Bool = false)`, passing `shuffle` to `player.play`.

`QuickPlay+Choice.swift`:

```swift
import Foundation
import PlayarrAPI
import PlayarrPlayer

extension QuickPlay {
  /// Something to play, from Siri (`MediaRequestResolver`) or a CarPlay row (`CarCatalog`).
  public enum Choice: Hashable, Sendable {
    case feelingLucky
    case favorites(shuffle: Bool)
    case mix(key: String, title: String)
    case album(id: Int, title: String, artist: String, shuffle: Bool)
    /// An artist's songs, shuffled.
    case artist(id: Int, name: String)
    /// The song, then songs like it.
    case song(Track)
    case playlist(id: Int, name: String, shuffle: Bool)
    /// An album, playlist, mix or Favorites downloaded to this device (`PinnedDownload.key`).
    case download(key: String, title: String, shuffle: Bool)
    case radioFromCurrent
    /// What's queued, from where it paused.
    case resume

    /// What Siri says it's playing.
    public var spoken: (title: String, artist: String?) {
      switch self {
      case .feelingLucky: ("Feeling lucky", nil)
      case .favorites: ("Favorites", nil)
      case .mix(_, let title), .playlist(_, let title, _), .download(_, let title, _): (title, nil)
      case .album(_, let title, let artist, _): (title, artist)
      case .artist(_, let name): (name, nil)
      case .song(let track): (track.title, track.artistName)
      case .radioFromCurrent: ("Radio", nil)
      case .resume: ("Resume", nil)
      }
    }
  }

  public func play(_ choice: Choice) async throws(Failure) {
    switch choice {
    case .feelingLucky: try await feelingLucky()
    case .favorites(let shuffle): try await playFavorites(shuffle: shuffle)
    case .mix(let key, _): try await playMix(key)
    case .album(let id, _, _, let shuffle): try await playAlbum(id, shuffle: shuffle)
    case .artist(let id, let name):
      let session = try signedIn()
      let tracks = try await ask(session) { try await $0.send(API.Library.artistTracks(id: id)) }
      session.player.play(tracks, source: PlaySource(label: name, href: "/artists/\(id)"), shuffle: true)
    case .song(let track):
      await try signedIn().player.startRadio(track)
    case .playlist(let id, _, let shuffle):
      let session = try signedIn()
      let playlist = try await ask(session) { try await $0.send(API.Playlists.get(id: id)) }
      let tracks = playlist.items.compactMap(\.track)
      guard !tracks.isEmpty else { throw .notFound(playlist.name) }
      session.player.play(tracks, source: PlaySource(label: playlist.name, href: "/playlists/\(id)"), shuffle: shuffle)
    case .download(let key, _, let shuffle):
      let session = try signedIn()
      guard let pin = downloads().first(where: { $0.key == key }), !pin.tracks.isEmpty else { throw .notDownloaded }
      session.player.play(pin.tracks, source: PlaySource(label: pin.title, href: pin.href), shuffle: shuffle)
    case .radioFromCurrent: try await startRadio()
    case .resume:
      let player = try playing()
      player.setPlaying(true)
    }
  }
}
```

Give `playAlbum` a `shuffle: Bool = false` parameter. `signedIn()`, `ask` and `playing()` are `private` in `QuickPlay.swift`: make them `fileprivate`→internal (drop `private`) so the extension sees them. `await try` is wrong order: write `let session = try signedIn(); await session.player.startRadio(track)`.

**Step 4: Run the tests** (same command) → PASS. Then the whole package: `swift test --disable-sandbox` in `Packages/PlayarrUI` → PASS (`QuickPlayTests` still green).

**Step 5: Commit**

```bash
git add apps/ios/Packages/PlayarrUI
git commit -m "QuickPlay.Choice: everything Siri and the car can start, as one value (Feeling lucky, Favorites in order or shuffled, a mix, an album, an artist shuffled, a song then its radio, a playlist, a download, radio from the song playing, resume), played by QuickPlay.play with the same spoken failures, plus Not downloaded, Couldn't find and Can't reach your server. Tests: each choice and its failures"
```

---

### Task 2: `MediaRequest` and `MediaRequestResolver`

What Siri heard, as plain values, and the rules that pick something to play (Plan 12's Siri table).

**Files:**
- Create: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Siri/MediaRequest.swift`
- Create: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Siri/MediaRequestResolver.swift`
- Create: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Siri/SpokenName.swift` (normalizing)
- Test: `apps/ios/Packages/PlayarrUI/Tests/PlayarrUITests/MediaRequestResolverTests.swift`

**Step 1: Write the failing tests**

```swift
import Foundation
import PlayarrAPI
import PlayarrPlayer
import Testing
@testable import PlayarrUI

@MainActor @Suite struct MediaRequestResolverTests {
  private func resolve(_ request: MediaRequest, api: FakeAPI = .demoLibrary(), downloads: [PinnedDownload] = []) async throws -> QuickPlay.Choice {
    let session = demoSession(api: api)
    session.player.play(Demo.dummyTracks)
    return try await MediaRequestResolver(session: session, downloads: { downloads }).resolve(request)
  }

  @Test func nothingNamedIsFeelingLucky() async throws {
    #expect(try await resolve(MediaRequest()) == .feelingLucky)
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
    #expect(!api.calls.contains { $0.path == "/api/search" })
  }

  @Test func aMoodPlaysItsMix() async throws {
    let api = FakeAPI.demoLibrary()
    var chill = Demo.mix
    chill.key = "chill"; chill.kind = .chill; chill.title = "Chill"
    api.on(.get, "/api/mixes", [Demo.mix, chill])
    #expect(try await resolve(MediaRequest(name: "something relaxing"), api: api) == .mix(key: "chill", title: "Chill"))
    #expect(try await resolve(MediaRequest(moods: ["chill"]), api: api) == .mix(key: "chill", title: "Chill"))
  }

  @Test func theKindSaidWins() async throws {
    let album = try await resolve(MediaRequest(kind: .album, name: "mezzanine"))
    #expect(album == .album(id: Demo.mezzanine.id, title: "Mezzanine", artist: "Massive Attack", shuffle: false))
    let song = try await resolve(MediaRequest(kind: .song, name: "teardrop", artist: "massive attack"))
    #expect(song == .song(Demo.mezzanineTracks.first { $0.title == "Teardrop" }!))
  }

  @Test func anExactNameGoesArtistAlbumSongPlaylist() async throws {
    #expect(try await resolve(MediaRequest(name: "Massive Attack")) == .artist(id: Demo.artist.id, name: "Massive Attack"))
    #expect(try await resolve(MediaRequest(name: "Dummy")) == .album(id: Demo.dummy.id, title: "Dummy", artist: Demo.dummy.artistName, shuffle: false))
    #expect(try await resolve(MediaRequest(name: Demo.playlist.name)) == .playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: false))
  }

  @Test func onlyAnAlbumOrAnArtistNamed() async throws {
    #expect(try await resolve(MediaRequest(album: "Protection")) == .album(id: Demo.protection.id, title: "Protection", artist: "Massive Attack", shuffle: false))
    #expect(try await resolve(MediaRequest(artist: "Portishead")) == .artist(id: Demo.otherArtist.id, name: "Portishead"))
  }

  @Test func nothingFound() async {
    await #expect(throws: QuickPlay.Failure.notFound("Kind of Blue")) { try await resolve(MediaRequest(name: "Kind of Blue")) }
  }

  @Test func outOfReachSearchesTheDownloads() async throws {
    let pin = PinnedDownload(key: "album:\(Demo.dummy.id)", title: "Dummy", subtitle: "Portishead", href: "/albums/\(Demo.dummy.id)", tracks: Demo.dummyTracks)
    let api = FakeAPI()
    api.fail(.get, "/api/search", status: 0, "offline")  // see Step 1 note
    #expect(try await resolve(MediaRequest(name: "dummy"), api: api, downloads: [pin]) == .download(key: pin.key, title: "Dummy", shuffle: false))
    #expect(try await resolve(MediaRequest(artist: "portishead"), api: api, downloads: [pin]) == .download(key: pin.key, title: "Dummy", shuffle: true))
    await #expect(throws: QuickPlay.Failure.unreachable) { try await resolve(MediaRequest(name: "Mezzanine"), api: api, downloads: [pin]) }
  }

  @Test func namesAreComparedLoosely() {
    #expect(SpokenName("The Beatles") == SpokenName("beatles"))
    #expect(SpokenName("Sigur Rós") == SpokenName("sigur ros"))
    #expect(SpokenName("AC/DC") == SpokenName("ac dc"))
  }
}
```

Notes for this step:
- `Demo.search(_:)` and `Demo.routes` answer `/api/search` from the demo library; check how `FakeAPI` matches the search query (it may ignore the `q` parameter, in which case register `api.on(.get, "/api/search", Demo.search("…"))` per test, or extend `FakeAPI` to answer by query if it already can: read `Tests/PlayarrUITests/Support/FakeAPI.swift`).
- For "out of reach", make `FakeAPI` throw `APIError.offline` for every path (read `FakeAPI` for a way to fail with a thrown error; if there is none, use `OfflineAPI()` from `Demo/OfflineAPI.swift` and change the helper to take `any APISending`). Mixes and playlists also fail then; the resolver must treat that as "none" and carry on to the downloads.
- Look up the demo's real titles (`Demo.swift`): Teardrop is on Mezzanine, Dummy is Portishead's; adjust where they differ.

**Step 2: Run, expect a compile failure** → `swift test --disable-sandbox --filter MediaRequestResolverTests`.

**Step 3: Implement**

`SpokenName.swift`:

```swift
import Foundation

/// A name as Siri hears it and the library writes it, compared loosely: case, accents, punctuation and a leading "the"
/// don't count ("The Beatles" is "beatles", "Sigur Rós" is "sigur ros", "AC/DC" is "ac dc").
struct SpokenName: Hashable, Sendable {
  let words: String

  init(_ text: String) {
    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    let spaced = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
    var parts = String(spaced).split(separator: " ").map(String.init)
    if parts.count > 1, parts.first == "the" { parts.removeFirst() }
    words = parts.joined(separator: " ")
  }

  func contains(_ other: SpokenName) -> Bool { !other.words.isEmpty && " \(words) ".contains(" \(other.words) ") }
}
```

`MediaRequest.swift`:

```swift
/// What Siri heard, as plain values (the app maps `INMediaSearch` onto it).
public struct MediaRequest: Equatable, Sendable {
  public enum Kind: Sendable { case unspecified, song, album, artist, playlist }

  public var kind: Kind
  public var name: String?
  public var artist: String?
  public var album: String?
  public var moods: [String]
  public var shuffle: Bool?
  /// "Play more like this".
  public var moreLikeThis: Bool

  public init(
    kind: Kind = .unspecified, name: String? = nil, artist: String? = nil, album: String? = nil, moods: [String] = [],
    shuffle: Bool? = nil, moreLikeThis: Bool = false
  ) {
    self.kind = kind
    self.name = name?.trimmingCharacters(in: .whitespaces).nilIfEmpty
    self.artist = artist?.trimmingCharacters(in: .whitespaces).nilIfEmpty
    self.album = album?.trimmingCharacters(in: .whitespaces).nilIfEmpty
    self.moods = moods
    self.shuffle = shuffle
    self.moreLikeThis = moreLikeThis
  }

  var namesNothing: Bool { name == nil && artist == nil && album == nil && moods.isEmpty }
}
```

(`nilIfEmpty`: add a small `private extension String` in the file if the codebase has none; `grep -rn "nilIfEmpty" Packages` first.)

`MediaRequestResolver.swift`, the rules in order:

```swift
import Foundation
import PlayarrAPI
import PlayarrPlayer

/// Plan 12's Siri table: what Siri heard → something to play. Never asks "which one?": the best match plays.
@MainActor
public struct MediaRequestResolver {
  let session: AccountSession
  let downloads: @MainActor () -> [PinnedDownload]

  public init(session: AccountSession, downloads: (@MainActor () -> [PinnedDownload])? = nil) {
    self.session = session
    self.downloads = downloads ?? { [weak player = session.player] in player?.downloads.downloads ?? [] }
  }

  static let favoriteWords: Set<SpokenName> = ["favorites", "favourites", "my favorites", "my favourites", "hearts", "liked songs", "my likes"].map(SpokenName.init).reduce(into: []) { $0.insert($1) }

  /// Mood words → the mood mix's kind.
  static let moodWords: [(MixKind, [String])] = [
    (.chill, ["chill", "chilled", "relax", "relaxing", "relaxed", "calm", "mellow"]),
    (.focus, ["focus", "concentrate", "concentration", "study", "studying", "work", "working"]),
    (.winddown, ["wind down", "sleep", "sleepy", "unwind", "bedtime"]),
    (.energy, ["energy", "energetic", "upbeat", "workout", "pump", "party", "boost"]),
  ]

  public func resolve(_ request: MediaRequest) async throws(QuickPlay.Failure) -> QuickPlay.Choice {
    if request.moreLikeThis { return .radioFromCurrent }
    let shuffle = request.shuffle ?? false
    if let name = request.name, Self.favoriteWords.contains(SpokenName(name)) { return .favorites(shuffle: shuffle) }
    if request.namesNothing { return .feelingLucky }

    let mixes = await loadedMixes()
    if let name = request.name, request.kind == .unspecified || request.kind == .playlist,
      let mix = mixes.first(where: { SpokenName($0.title) == SpokenName(name) }) {
      return .mix(key: mix.key, title: mix.title)
    }
    if let kind = Self.mood(in: request), let mix = mixes.first(where: { $0.kind == kind }) {
      return .mix(key: mix.key, title: mix.title)
    }

    do {
      if let choice = try await fromLibrary(request, shuffle: shuffle) { return choice }
    } catch {
      if let choice = Self.match(request, in: downloads()) { return choice }
      throw .unreachable
    }
    throw .notFound(request.name ?? request.album ?? request.artist ?? "that")
  }

  static func mood(in request: MediaRequest) -> MixKind? {
    let said = ([request.name].compactMap { $0 } + request.moods).map(SpokenName.init)
    return moodWords.first { _, words in words.map(SpokenName.init).contains { word in said.contains { $0.contains(word) } } }?.0
  }

  /// The server's search, then the account's playlists. Throws when the server can't be reached.
  private func fromLibrary(_ request: MediaRequest, shuffle: Bool) async throws -> QuickPlay.Choice? {
    let query = request.name ?? request.album ?? request.artist ?? ""
    let results = try await session.api.send(API.Search.library(query))
    let artist = request.artist.map(SpokenName.init)
    let byArtist: (String) -> Bool = { name in artist.map { SpokenName(name) == $0 } ?? true }
    let albums = results.albums.filter { byArtist($0.artistName) }
    let tracks = results.tracks.filter { byArtist($0.artistName) }
    let said = SpokenName(query)
    let albumChoice: (Album) -> QuickPlay.Choice = { .album(id: $0.id, title: $0.title, artist: $0.artistName, shuffle: shuffle) }
    let artistChoice: (Artist) -> QuickPlay.Choice = { .artist(id: $0.id, name: $0.name) }

    switch request.kind {
    case .artist: return (results.artists.first { SpokenName($0.name) == said } ?? results.artists.first).map(artistChoice)
    case .album: return (albums.first { SpokenName($0.title) == said } ?? albums.first).map(albumChoice)
    case .song: return (tracks.first { SpokenName($0.title) == said } ?? tracks.first).map { .song($0) }
    case .playlist: return await playlist(named: said, shuffle: shuffle)
    case .unspecified:
      if request.name == nil, request.album == nil, let found = results.artists.first(where: { SpokenName($0.name) == said }) ?? results.artists.first {
        return artistChoice(found)
      }
      if request.name == nil, let found = albums.first(where: { SpokenName($0.title) == said }) ?? albums.first { return albumChoice(found) }
      if let found = results.artists.first(where: { SpokenName($0.name) == said }) { return artistChoice(found) }
      if let found = albums.first(where: { SpokenName($0.title) == said }) { return albumChoice(found) }
      if let found = tracks.first(where: { SpokenName($0.title) == said }) { return .song(found) }
      if let found = await playlist(named: said, shuffle: shuffle) { return found }
      if let found = results.artists.first { return artistChoice(found) }
      if let found = albums.first { return albumChoice(found) }
      return tracks.first.map { .song($0) }
    }
  }

  private func playlist(named said: SpokenName, shuffle: Bool) async -> QuickPlay.Choice? {
    if session.playlists.playlists == nil { await session.playlists.load() }
    return session.playlists.playlists?.first { SpokenName($0.name) == said }.map { .playlist(id: $0.id, name: $0.name, shuffle: shuffle) }
  }

  private func loadedMixes() async -> [MixSummary] {
    if session.mixes.mixes == nil { await session.mixes.load() }
    return session.mixes.mixes ?? []
  }

  /// Out of reach: a download by its title (an album, playlist or mix), else one holding the artist's songs, shuffled.
  static func match(_ request: MediaRequest, in downloads: [PinnedDownload]) -> QuickPlay.Choice? {
    if let name = request.name ?? request.album {
      let said = SpokenName(name)
      if let pin = downloads.first(where: { SpokenName($0.title) == said }) {
        return .download(key: pin.key, title: pin.title, shuffle: request.shuffle ?? false)
      }
    }
    if let artist = (request.artist ?? request.name).map(SpokenName.init),
      let pin = downloads.first(where: { $0.tracks.contains { SpokenName($0.artistName) == artist } }) {
      return .download(key: pin.key, title: pin.title, shuffle: true)
    }
    return nil
  }
}
```

The `fromLibrary` order follows the table: the kind said wins; else an exact name as artist, album, song, playlist; else the first near match. Siri often fills only `artistName` ("Play Portishead") or only `albumName`: the two early returns under `.unspecified` handle those. Fix the code where the tests disagree with the table, not the tests.

**Step 4: Run** → PASS; whole package → PASS.

**Step 5: Commit**

```bash
git add apps/ios/Packages/PlayarrUI
git commit -m "Siri's side of plan 12 in PlayarrUI: MediaRequest (what Siri heard) and MediaRequestResolver, plan 12's table in order: more like this, favorites, nothing named for Feeling lucky, a mix by its name, a mood's mix, then the server's search (the kind said wins, else an exact artist, album, song or playlist, else the first near match), and the downloads when the server's out of reach. Names compared loosely (SpokenName: case, accents, punctuation, a leading the). Tests: each row of the table, out of reach, not found"
```

---

### Task 3: `SiriNames`, the names Siri should know

**Files:**
- Create: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Siri/SiriNames.swift`
- Modify: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/AppModel.swift` (a `siriNames` hook called from `syncSession()`, like `WidgetPublisher`)
- Test: `apps/ios/Packages/PlayarrUI/Tests/PlayarrUITests/SiriNamesTests.swift`

**Step 1: Failing tests**

```swift
@MainActor @Suite struct SiriNamesTests {
  @Test func playlistsThenMixesOnceEach() {
    var other = Demo.playlist
    other.id = 99; other.name = Demo.mix.title
    #expect(SiriNames.names(playlists: [Demo.playlist, other], mixes: [Demo.mix]) == [Demo.playlist.name, Demo.mix.title])
  }

  @Test func setsTheActiveAccountsAndClearsOnSignOut() async {
    var set: [[String]] = []
    let names = SiriNames { set.append($0) }
    await names.update(session: demoSession())
    #expect(set.last?.contains(Demo.playlist.name) == true)
    await names.update(session: nil)
    #expect(set.last == [])
  }
}
```

**Step 2: Run** → fails to compile.

**Step 3: Implement**

```swift
import PlayarrAPI

/// The names Siri should know for the account listening (plan 12): its playlists' and mixes' names, so it hears
/// "Pulled from the crates" as a name. Set again on switching accounts, cleared on signing out. `set` is
/// `INVocabulary`'s in the app (`.mediaPlaylistTitle`); tests record it.
@MainActor
public final class SiriNames {
  private let set: @MainActor ([String]) -> Void

  public init(set: @escaping @MainActor ([String]) -> Void) {
    self.set = set
  }

  public func update(session: AccountSession?) async {
    guard let session else { return set([]) }
    if session.playlists.playlists == nil { await session.playlists.load() }
    if session.mixes.mixes == nil { await session.mixes.load() }
    set(Self.names(playlists: session.playlists.playlists ?? [], mixes: session.mixes.mixes ?? []))
  }

  static func names(playlists: [PlaylistSummary], mixes: [MixSummary]) -> [String] {
    var seen = Set<String>()
    return (playlists.map(\.name) + mixes.map(\.title)).filter { seen.insert($0).inserted }
  }
}
```

In `AppModel`: add `@ObservationIgnored public var siriNames: SiriNames?` and, at the end of `syncSession()` (after the widget publisher is told), `if let siriNames { Task { await siriNames.update(session: session) } }`. Read `syncSession()` first and follow how `widgets` is told; signing out must reach `update(session: nil)`. The demo and UI-test models leave it nil.

**Step 4: Run** → PASS; the package → PASS.

**Step 5: Commit** ("SiriNames: the account's playlist and mix names for Siri to know, set when the session opens and cleared on signing out (AppModel.siriNames, nil in the demo). Tests").

---

### Task 4: The app's Siri handlers

The app target, iOS only. No unit tests here (SiriKit types); the build is the check, and the device checklist the proof.

**Files:**
- Create: `apps/ios/Playarr/AppModelHolder.swift`
- Create: `apps/ios/Playarr/Siri/MediaRequest+Intents.swift`
- Create: `apps/ios/Playarr/Siri/PlayMediaHandler.swift`
- Create: `apps/ios/Playarr/Siri/MediaAffinityHandler.swift`
- Create: `apps/ios/Playarr/Siri/AddMediaHandler.swift`
- Modify: `apps/ios/Playarr/PlayarrApp.swift` (set the holder, the vocabulary, Siri's authorization)
- Modify: `apps/ios/Playarr/AppDelegate.swift` (`application(_:handlerFor:)`)
- Modify: `apps/ios/Config/Info.plist` (`INIntentsSupported`, `NSSiriUsageDescription`)
- Modify: `apps/ios/Config/Playarr.entitlements` (`com.apple.developer.siri`)

**Step 1: `AppModelHolder`**

```swift
import PlayarrUI

/// The app's one `AppModel`, for what the system starts outside SwiftUI: Siri's handlers (`AppDelegate`) and the
/// CarPlay scene. Set once in `PlayarrApp.init`.
@MainActor
enum AppModelHolder {
  static var model: AppModel?
}
```

In `PlayarrApp.init`, after `AppDependencyManager.shared.add(dependency: model)`: `AppModelHolder.model = model`, and, for the live model only (not the UI tests' — check `ProcessInfo.processInfo.arguments.contains("-UITests")` under `#if DEBUG`), `model.siriNames = SiriNames { names in INVocabulary.shared().setVocabularyStrings(NSOrderedSet(array: names), of: .mediaPlaylistTitle) }`. Import `Intents`.

Siri's authorization: once a session is open, `if INPreferences.siriAuthorizationStatus() == .notDetermined { INPreferences.requestSiriAuthorization { _ in } }`. Put it in `RootView`'s signed-in branch via a `.task` in `PlayarrApp.root`, guarded by `model.session != nil` and not under `-UITests`.

**Step 2: `MediaRequest+Intents.swift`**

```swift
import Intents
import PlayarrUI

extension MediaRequest {
  /// `INPlayMediaIntent`'s search as plan 12's request.
  init(_ intent: INPlayMediaIntent) {
    let search = intent.mediaSearch
    let kind: Kind = switch search?.mediaType {
    case .song: .song
    case .album: .album
    case .artist: .artist
    case .playlist: .playlist
    default: .unspecified
    }
    self.init(
      kind: kind, name: search?.mediaName, artist: search?.artistName, album: search?.albumName,
      moods: search?.moodNames ?? [], shuffle: intent.playShuffled,
      moreLikeThis: search?.reference == .currentlyPlaying)
  }
}
```

**Step 3: `PlayMediaHandler.swift`**

```swift
import Intents
import PlayarrAPI
import PlayarrUI

/// "Play … on Playarr": resolved by plan 12's rules (`MediaRequestResolver`), played in the app's process.
final class PlayMediaHandler: NSObject, INPlayMediaIntentHandling {
  func resolveMediaItems(for intent: INPlayMediaIntent) async -> [INPlayMediaMediaItemResolutionResult] {
    switch await Self.choose(intent) {
    case .success(let choice): [.success(with: Self.item(choice))]
    case .failure: [.unsupported()]
    }
  }

  func handle(intent: INPlayMediaIntent) async -> INPlayMediaIntentResponse {
    guard case .success(let choice) = await Self.choose(intent) else { return INPlayMediaIntentResponse(code: .failureUnknownMediaType, userActivity: nil) }
    do {
      try await MainActor.run { () async throws(QuickPlay.Failure) in
        let model = AppModelHolder.model
        model?.syncSession()
        try await QuickPlay(session: model?.session).play(choice)
      }
      return INPlayMediaIntentResponse(code: .success, userActivity: nil)
    } catch {
      return INPlayMediaIntentResponse(code: .failure, userActivity: nil)
    }
  }

  @MainActor
  static func choose(_ intent: INPlayMediaIntent) async -> Result<QuickPlay.Choice, QuickPlay.Failure> {
    let model = AppModelHolder.model
    model?.syncSession()
    guard let session = model?.session else { return .failure(.signedOut) }
    do { return .success(try await MediaRequestResolver(session: session).resolve(MediaRequest(intent))) }
    catch { return .failure(error) }
  }

  static func item(_ choice: QuickPlay.Choice) -> INMediaItem {
    let type: INMediaItemType = switch choice {
    case .album: .album
    case .artist: .artist
    case .song: .song
    case .playlist, .mix, .favorites, .download: .playlist
    default: .music
    }
    let spoken = choice.spoken
    return INMediaItem(identifier: String(describing: choice).prefix(200).description, title: spoken.title, type: type, artwork: nil, artist: spoken.artist)
  }
}
```

The resolve and the handle each resolve the request: cheap, the second call's answers come from the caches. If the `MainActor.run` with a typed-throws closure doesn't compile, make `handle` a `@MainActor` helper that returns `Bool`. Failure codes: map `.signedOut` to `.failureRequiringAppLaunch` and `.unreachable` to `.failureNoUnplayedContent` only if that reads better on a device; otherwise `.failure`. Check the exact `INPlayMediaIntentResponseCode` cases in the SDK.

**Step 4: `MediaAffinityHandler.swift`** (`INUpdateMediaAffinityIntentHandling`): resolve `mediaItems` to the song playing (`model.session?.player.queue.currentTrack`, `.unsupported()` when nothing's playing); `resolveAffinityType` accepts `.like` and `.dislike`; `handle` calls `await session.favorites.set(track, favorite: intent.affinityType == .like)` and answers `.success`.

**Step 5: `AddMediaHandler.swift`** (`INAddMediaIntentHandling`): media items → the song playing; `resolveMediaDestination`: a `.playlist(name)` destination matched loosely (`SpokenName` is internal to PlayarrUI: add a `public static func playlist(named:in:) -> PlaylistSummary?` on `MediaRequestResolver` or make a small public helper) among `session.playlists.addable`; none named → Favorites (`.library` destination). `handle`: `await session.playlists.add([track], to: id)` or `await session.favorites.set(track, favorite: true)`.

**Step 6: `AppDelegate`**

```swift
func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
  switch intent {
  case is INPlayMediaIntent: PlayMediaHandler()
  case is INUpdateMediaAffinityIntent: MediaAffinityHandler()
  case is INAddMediaIntent: AddMediaHandler()
  default: nil
  }
}
```

**Step 7: `Info.plist` and entitlements**

`Info.plist`:

```xml
<key>INIntentsSupported</key>
<array>
  <string>INPlayMediaIntent</string>
  <string>INUpdateMediaAffinityIntent</string>
  <string>INAddMediaIntent</string>
</array>
<key>NSSiriUsageDescription</key>
<string>Siri plays your library when you ask, like “Play Mezzanine on Playarr”.</string>
```

`Playarr.entitlements`: add `<key>com.apple.developer.siri</key><true/>`.

**Step 8: Build** → `make -C apps/ios build` (unsandboxed) succeeds. Fix compile errors against the SDK; keep behavior as specified.

**Step 9: Commit** ("Siri media requests in the app (plan 12): INPlayMediaIntent resolved by MediaRequestResolver and played through QuickPlay in the app's process, I like this song and I don't like this (INUpdateMediaAffinityIntent) on the song playing, Add this to <playlist> or to Favorites (INAddMediaIntent); the handlers from AppDelegate, the app's model through AppModelHolder; the account's playlist and mix names given to Siri (INVocabulary); Siri's capability and usage text; Siri's permission asked once a session opens").

---

### Task 5: `release.mjs` checks the Siri capability

**Files:**
- Modify: `apps/ios/scripts/release.mjs:141-149,176-184`
- Test: `apps/ios/scripts/release.test.mjs`

**Step 1: Failing test** in `release.test.mjs`:

```js
test('withoutSiri names an app signed without the Siri capability', () => {
  assert.deepEqual(withoutSiri('<dict><key>com.apple.developer.siri</key><true/></dict>'), false);
  assert.deepEqual(withoutSiri('<dict/>'), true);
});
```

(import `withoutSiri`). **Step 2:** `node --test apps/ios/scripts/release.test.mjs` → fails.

**Step 3:** in `release.mjs` export `withoutSiri(xml)` returning `!/<key>com\.apple\.developer\.siri<\/key>\s*<true\/>/.test(xml)`, and after the App Group check: read the app's entitlements once (reuse the `codesign` output for `Playarr.app`) and `fail('Playarr.app signed without Siri: turn on Siri for me.tracklistme.playarr in the developer portal (Identifiers → Capabilities), then try again.')` when missing. Update the step's text to "Checking the app's entitlements (App Group, Siri)".

**Step 4:** `make -C apps/ios test-scripts` → PASS.

**Step 5: Commit** ("release.mjs checks the exported app carries Siri, as it does the App Group. Test").

---

### Task 6: Phase 1 docs and push

**Files:** `docs/ios/README.md` (§5: Siri media requests, a paragraph after the App Intents one), `docs/ios/conventions.md` (§1: Info.plist's `INIntentsSupported` and Siri usage text; Entitlements: Siri for the app), `docs/plans/2026-11-05-ios-device-checklist.md` (a "Siri media (plan 12)" section: each row of plan 12's Siri table said on the phone, with AirPods, with the server out of reach; I like this song; Add this to a playlist; the vocabulary recognizing a playlist's name), `docs/plans/2026-12-08-12-carplay-and-siri.md` (Progress: phase 1 built).

Run `make -C apps/ios test-packages` and `make -C apps/ios build` once more, commit ("Docs for plan 12's phase 1: …"), then push (unsandboxed): `git push`.

---

## Phase 2: The CarPlay screens

### Task 7: `CarCatalog`

What every CarPlay screen shows, as values.

**Files:**
- Create: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Car/CarModel.swift` (`CarLimits`, `CarArt`, `CarList`, `CarAction`, `CarRow`, `CarSection`, `CarTab`, `CarScreen`, `CarShelves`)
- Create: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Car/CarCatalog.swift`
- Test: `apps/ios/Packages/PlayarrUI/Tests/PlayarrUITests/CarCatalogTests.swift`

**The model** (`CarModel.swift`):

```swift
import PlayarrAPI
import PlayarrPlayer

/// How much a car lets a screen hold (`CPListTemplate.maximumItemCount`, `maximumSectionCount`,
/// `CPListImageRowItem.maximumImageCount`), read when the screens are built.
public struct CarLimits: Equatable, Sendable {
  public var items: Int
  public var sections: Int
  public var coversPerRow: Int

  public init(items: Int, sections: Int, coversPerRow: Int) {
    self.items = items
    self.sections = sections
    self.coversPerRow = coversPerRow
  }
}

public enum CarArt: Hashable, Sendable {
  /// A cover or photo by its server path.
  case cover(String?)
  /// A mix's cover, drawn as Home draws it.
  case mix(MixSummary)
  case symbol(String)
}

/// A list a row opens.
public enum CarList: Hashable, Sendable {
  case favorites, playlists, artists, albums
  case artist(id: Int, name: String)
}

public enum CarAction: Hashable, Sendable {
  case play(QuickPlay.Choice)
  case open(CarList)
}

public struct CarRow: Hashable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var subtitle: String?
  public var art: CarArt?
  /// Nil for a row that only says something ("Can't reach your server.").
  public var action: CarAction?
}

public enum CarSection: Hashable, Sendable {
  case rows(header: String?, [CarRow])
  /// A row of covers under a title (`CPListImageRowItem`).
  case covers(title: String, [CarRow])
}

public struct CarTab: Hashable, Sendable, Identifiable {
  public enum Kind: String, Sendable { case home, mixes, library, downloads }
  public var kind: Kind
  public var title: String
  public var symbol: String
  public var sections: [CarSection]
  public var id: Kind { kind }
}

public enum CarScreen: Equatable, Sendable {
  case notSignedIn
  case tabs([CarTab])
}

/// What the account has, for the car's tabs (`CarLibrary.shelves()`).
public struct CarShelves: Equatable, Sendable {
  public var reachable: Bool
  public var current: Track?
  public var playing: Bool
  public var heardLately: [Album]
  public var recentlyAdded: [Album]
  public var mixes: [MixSummary]
  public var downloads: [PinnedDownload]
  // memberwise public init with defaults: reachable true, the rest empty / nil / false
}
```

**Step 1: Failing tests**

```swift
@MainActor @Suite struct CarCatalogTests {
  let roomy = CarLimits(items: 100, sections: 10, coversPerRow: 8)
  var shelves: CarShelves {
    CarShelves(reachable: true, current: nil, playing: false, heardLately: Demo.albums, recentlyAdded: Demo.albums.reversed(), mixes: [Demo.mix], downloads: [])
  }

  @Test func nobodySignedIn() {
    #expect(CarCatalog.screen(signedIn: false, shelves: shelves, limits: roomy) == .notSignedIn)
  }

  @Test func fourTabsInOrder() throws {
    guard case .tabs(let tabs) = CarCatalog.screen(signedIn: true, shelves: shelves, limits: roomy) else { Issue.record(); return }
    #expect(tabs.map(\.kind) == [.home, .mixes, .library, .downloads])
    #expect(tabs.map(\.title) == ["Home", "Mixes", "Library", "Downloads"])
  }

  @Test func homeStartsWithOneTapToMusic() throws {
    let home = try tab(.home)
    guard case .rows(_, let rows) = home.sections[0] else { Issue.record(); return }
    #expect(rows.map(\.title) == ["Feeling lucky", "Play my Favorites"])
    #expect(rows.map(\.action) == [.play(.feelingLucky), .play(.favorites(shuffle: false))])
    #expect(home.sections.dropFirst().map(\.title) == ["Jump back in", "Recently added"])
  }

  @Test func resumeWhenSomethingsPaused() throws {
    var paused = shelves
    paused.current = Demo.dummyTracks[0]
    let rows = try firstRows(.home, paused)
    #expect(rows.last?.title == "Resume")
    #expect(rows.last?.subtitle == "\(Demo.dummyTracks[0].title) · \(Demo.dummyTracks[0].artistName)")
    paused.playing = true
    #expect(try firstRows(.home, paused).map(\.title) == ["Feeling lucky", "Play my Favorites"])
  }

  @Test func mixesSplitMadeForYouFromMoods() throws {
    var chill = Demo.mix
    chill.key = "chill"; chill.kind = .chill; chill.title = "Chill"
    var withMoods = shelves
    withMoods.mixes = [Demo.mix, chill]
    let mixes = try tab(.mixes, withMoods)
    #expect(mixes.sections.map(\.title) == ["Made for you", "Moods"])
  }

  @Test func libraryRowsOpenLists() throws {
    #expect(try firstRows(.library).map(\.action) == [.open(.favorites), .open(.playlists), .open(.artists), .open(.albums)])
  }

  @Test func downloadsPlayOrSayNone() throws {
    #expect(try firstRows(.downloads).map(\.title) == ["Nothing in the record bag yet."])
    var kept = shelves
    kept.downloads = [PinnedDownload(key: "album:3", title: "Dummy", subtitle: "Portishead", href: "/albums/3", tracks: Demo.dummyTracks)]
    #expect(try firstRows(.downloads, kept).first?.action == .play(.download(key: "album:3", title: "Dummy", shuffle: false)))
  }

  @Test func outOfReachSaysSoButDownloadsGoOn() throws {
    var away = shelves
    away.reachable = false
    away.downloads = [PinnedDownload(key: "album:3", title: "Dummy", href: "/albums/3", tracks: Demo.dummyTracks)]
    for kind in [CarTab.Kind.home, .mixes, .library] {
      #expect(try firstRows(kind, away).map(\.title) == ["Can't reach your server."])
      #expect(try firstRows(kind, away).first?.subtitle == "Downloads still play.")
    }
    #expect(try firstRows(.downloads, away).first?.title == "Dummy")
  }

  @Test func listsStopAtTheCarsLimits() throws {
    let tight = CarLimits(items: 3, sections: 2, coversPerRow: 2)
    guard case .tabs(let tabs) = CarCatalog.screen(signedIn: true, shelves: shelves, limits: tight) else { Issue.record(); return }
    let home = try #require(tabs.first)
    #expect(home.sections.count == 2)
    guard case .covers(_, let covers) = home.sections[1] else { Issue.record(); return }
    #expect(covers.count == 2)
    #expect(CarCatalog.artists(Array(repeating: Demo.artist, count: 10), limits: tight).flatMap(\.rows).count == 3)
  }

  @Test func theLists() {
    #expect(CarCatalog.favorites().flatMap(\.rows).map(\.action) == [.play(.favorites(shuffle: false)), .play(.favorites(shuffle: true))])
    #expect(CarCatalog.artists([Demo.otherArtist, Demo.artist], limits: roomy).flatMap(\.rows).map(\.title) == ["Massive Attack", "Portishead"])
    #expect(CarCatalog.artist(Demo.artistDetail(Demo.artist), limits: roomy).flatMap(\.rows).allSatisfy {
      if case .play(.album) = $0.action { true } else { false }
    })
    #expect(CarCatalog.playlists([Demo.playlist], limits: roomy).flatMap(\.rows).first?.action == .play(.playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: false)))
  }

  // helpers: tab(_:_:) and firstRows(_:_:) pull a tab out of the screen and its first section's rows (Issue.record()
  // and throw when missing); CarSection gets `title` (header or covers' title) and `rows` in the test file as an
  // extension if the source doesn't provide them.
}
```

**Step 2: Run** → compile failure.

**Step 3: Implement `CarCatalog`** as a caseless `enum` of `static func`s:
- `screen(signedIn:shelves:limits:) -> CarScreen`: `.notSignedIn` or the four tabs (titles Home, Mixes, Library, Downloads; symbols `house`, `sparkles`, `square.stack`, `arrow.down.circle`).
- Home: a `.rows(header: nil, …)` section with Feeling lucky (`symbol("dice")`), Play my Favorites (`symbol("heart")`), and Resume (`cover(current.coverUrl)`, subtitle "song · artist") when `current != nil && !playing`; then `.covers("Jump back in", heardLately)` and `.covers("Recently added", recentlyAdded)`, each only when not empty, each album a row `.play(.album(id:title:artist:shuffle: false))` with `cover(album.coverUrl)`.
- Mixes: `.covers("Made for you", …)` of the mixes whose kind isn't a mood (`.chill`, `.focus`, `.energy`, `.winddown`), as rows with `.mix(summary)` art, and `.rows(header: "Moods", …)` of the mood mixes, each `.play(.mix(key:title:))`; an empty account says `PageLines`' Made for you line if there is one (check `PageLines`), else drop the section.
- Library: rows Favorites (`heart`), Playlists (`music.note.list`), Artists (`music.mic`), Albums (`square.stack`), opening their lists.
- Downloads: a row per download (`cover(coverUrl)`, subtitle), `.play(.download(key:title:shuffle: false))`; none → one row with `PageLines.downloads`' title and no action.
- Out of reach (`!reachable`): Home, Mixes and Library are one section with one row, "Can't reach your server." / "Downloads still play.", no action.
- The lists: `favorites()` (Play, Shuffle), `playlists(_:limits:)`, `artists(_:limits:)` (sorted by `sortName`, subtitle "N albums" with `Format.plural`), `albums(_:limits:)`, `artist(_ detail: ArtistDetail, limits:)` (its albums, newest first by `year`).
- `limits`: `sections` caps sections per tab, `items` caps rows across a template (count every row and cover), `coversPerRow` caps a covers row.

**Step 4: Run** → PASS; the package → PASS.

**Step 5: Commit** ("CarCatalog (plan 12): what each CarPlay screen shows, as values: Home (Feeling lucky, Play my Favorites, Resume when something's paused, Jump back in and Recently added covers), Mixes (Made for you covers, Moods), Library (Favorites, Playlists, Artists A to Z, Albums), Downloads; Not signed in; Can't reach your server with Downloads going on; everything cut to the car's limits. Tests").

---

### Task 8: `CarLibrary`

Fetches what the catalog needs through the session's caches, so the car and the phone share answers.

**Files:**
- Create: `apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/Car/CarLibrary.swift`
- Test: `apps/ios/Packages/PlayarrUI/Tests/PlayarrUITests/CarLibraryTests.swift`

**Step 1: Failing tests**

```swift
@MainActor @Suite struct CarLibraryTests {
  @Test func shelvesFromTheServer() async {
    let session = demoSession()
    let shelves = await CarLibrary(session: session).shelves()
    #expect(shelves.reachable)
    #expect(!shelves.recentlyAdded.isEmpty)
    #expect(shelves.mixes == [Demo.mix])
  }

  @Test func outOfReach() async {
    let shelves = await CarLibrary(session: demoSession(api: OfflineAPI())).shelves()
    #expect(!shelves.reachable)
  }

  @Test func theListsShareTheSessionsCache() async throws {
    let api = FakeAPI.demoLibrary()
    let session = demoSession(api: api)
    let car = CarLibrary(session: session)
    _ = try await car.artists()
    _ = try await car.artists()
    #expect(api.calls.filter { $0.path == "/api/artists" }.count == 1)
  }
}
```

Check `demoSession(api:)` accepts `OfflineAPI` (`any APISending`), and how `FakeAPI.calls` records paths.

**Step 2: Run** → fails.

**Step 3: Implement**

```swift
import PlayarrAPI
import PlayarrPlayer

/// What the car's screens show, fetched through the session's `QueryCache` with Home's keys, so the car and the phone
/// share answers (plan 12).
@MainActor
public struct CarLibrary {
  let session: AccountSession

  public init(session: AccountSession) {
    self.session = session
  }

  public func shelves() async -> CarShelves {
    let api = session.api
    async let lately = try? session.queries.fetch(.recentAlbums) { try await api.send(API.Library.recentAlbums()) }
    async let added = try? session.queries.fetch(.albums(.added, limit: 14)) { try await api.send(API.Library.albums(sort: .added, limit: 14)) }
    if session.mixes.mixes == nil { await session.mixes.load() }
    let (heard, recent) = await (lately, added)
    let queue = session.player.queue
    return CarShelves(
      reachable: heard != nil || recent != nil, current: queue.currentTrack, playing: queue.playing,
      heardLately: heard ?? [], recentlyAdded: recent ?? [], mixes: session.mixes.mixes ?? [],
      downloads: session.player.downloads.downloads)
  }

  public func playlists() async -> [PlaylistSummary] {
    if session.playlists.playlists == nil { await session.playlists.load() }
    return session.playlists.playlists ?? []
  }

  public func artists() async throws -> [Artist] {
    let api = session.api
    return try await session.queries.fetch(.artists) { try await api.send(API.Library.artists()) }
  }

  public func albums(limit: Int) async throws -> [Album] {
    let api = session.api
    return try await session.queries.fetch(.albums(.added, limit: limit)) { try await api.send(API.Library.albums(sort: .added, limit: limit)) }
  }

  public func artist(_ id: Int) async throws -> ArtistDetail {
    let api = session.api
    return try await session.queries.fetch(.artist(id)) { try await api.send(API.Library.artist(id: id)) }
  }
}
```

`async let` with `@MainActor` captures may not compile under strict concurrency; if not, fetch the two in sequence. If `QueryCache.fetch` answers from its memory without calling twice only within a staleness window, the cache test still holds; check `QueryCache.fetch`.

**Step 4: Run** → PASS. **Step 5: Commit** ("CarLibrary: the car's shelves and lists through the session's caches with Home's keys; out of reach when neither album shelf answers. Tests").

---

### Task 9: The CarPlay scene, templates and Now Playing

App target, iOS only. Built against the SDK; tried by hand.

**Files:**
- Create: `apps/ios/Playarr/CarPlay/CarPlaySceneDelegate.swift`
- Create: `apps/ios/Playarr/CarPlay/CarController.swift`
- Create: `apps/ios/Playarr/CarPlay/CarTemplates.swift` (catalog values → `CPTemplate`s)
- Create: `apps/ios/Playarr/CarPlay/CarArtwork.swift` (covers at the car's size)
- Modify: `apps/ios/Config/Info.plist` (the CarPlay scene)

**Step 1: `Info.plist`**: inside `UIApplicationSceneManifest`, keep `UIApplicationSupportsMultipleScenes` false and add:

```xml
<key>UISceneConfigurations</key>
<dict>
  <key>CPTemplateApplicationSceneSessionRoleApplication</key>
  <array>
    <dict>
      <key>UISceneClassName</key>
      <string>CPTemplateApplicationScene</string>
      <key>UISceneConfigurationName</key>
      <string>CarPlay</string>
      <key>UISceneDelegateClassName</key>
      <string>$(PRODUCT_MODULE_NAME).CarPlaySceneDelegate</string>
    </dict>
  </array>
</dict>
```

Build and run the phone app on the simulator after this change and check it still opens its window (SwiftUI's `WindowGroup` keeps the phone's scene; if it doesn't, add the phone role's configuration with SwiftUI's scene delegate as Apple's "Using CarPlay with SwiftUI apps" describes).

**Step 2: `CarPlaySceneDelegate`**

```swift
import CarPlay
import UIKit

/// The car's screen (plan 12): connects a `CarController` to the app's model.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var controller: CarController?

  func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
    MainActor.assumeIsolated {
      guard let model = AppModelHolder.model else { return }
      controller = CarController(model: model, interface: interfaceController)
      controller?.start()
    }
  }

  func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
    MainActor.assumeIsolated {
      controller?.stop()
      controller = nil
    }
  }
}
```

**Step 3: `CarController`** (`@MainActor final class`):
- `start()`: `CPNowPlayingTemplate.shared` buttons (Step 5), then `rebuild()`, then follow the model: `withObservationTracking({ _ = model.session; _ = model.session?.player.queue.currentTrack; _ = model.session?.player.queue.playing; _ = model.session?.mixes.mixes; _ = model.session?.player.downloads.manifest }, onChange: { Task { @MainActor in self.rebuild() } })`, re-armed after each rebuild. Debounce rebuilds (one per 0.5 s at most) so a song change doesn't flicker the tabs.
- `rebuild()`: limits from `CPListTemplate.maximumItemCount`, `.maximumSectionCount`, `CPListImageRowItem.maximumImageCount`. No session → `CarCatalog.screen(signedIn: false, …)`. With one → `await CarLibrary(session:).shelves()` then the screen. A new account (compare `session.key`) replaces the root; the same account updates each tab's sections in place (`CPListTemplate.updateSections`) so the driver's place isn't lost.
- `.notSignedIn` → root `CPListTemplate(title: "Playarr", sections: [])` with `emptyViewTitleVariants = ["Not signed in"]`: an audio app may show only tab bar, list, grid, Now Playing, alert and action sheet templates, so not `CPInformationTemplate`. (No "open your iPhone": Apple's guidelines.)
- `.tabs` → `CPTabBarTemplate` of `CPListTemplate`s (`CarTemplates.list(for:)`), each tab's `tabTitle` and `tabImage = UIImage(systemName:)`.
- A row's handler: `.play(choice)` → `Task { try? await QuickPlay(session: model.session).play(choice); completion(); interface.pushTemplate(CPNowPlayingTemplate.shared, animated: true) }` (push Now Playing only if it isn't already on top); on failure, `completion()` and an alert template with the failure's text (`CPAlertTemplate(titleVariants: [text], actions: [CPAlertAction(title: "OK", style: .cancel) { _ in interface.dismissTemplate(animated: true) }])`). `.open(list)` → build the list with `CarLibrary` + `CarCatalog.<list>` and `pushTemplate`.
- `stop()`: drop the observation.

**Step 4: `CarTemplates`**: `CarSection.rows` → `CPListSection(items: rows.map(listItem), header: header, sectionIndexTitle: nil)`; `.covers` → a `CPListImageRowItem(text: title, images: placeholders)` whose `listImageRowHandler` plays the tapped cover's row action and whose images are replaced as they load (`update(_:)`); a `CPListItem` per row (`text`, `detailText`, `image`, `accessoryType = .disclosureIndicator` for `.open`, `isPlaying` for the row matching the current album or mix when cheap to tell). Placeholder art: the symbol, or a plain tile.

**Step 5: Now Playing** (in `CarController.start()`):

```swift
let now = CPNowPlayingTemplate.shared
now.isUpNextButtonEnabled = true
now.isAlbumArtistButtonEnabled = true
now.add(self)  // CPNowPlayingTemplateObserver: upNext → a CPListTemplate of the queue's coming songs (UpNextPreview), each jumping there; albumArtist → push the album's list (CarCatalog.artist / the album's songs)
like = CPNowPlayingImageButton(image: heart) { [weak self] _ in self?.toggleLike() }
radio = CPNowPlayingImageButton(image: UIImage(systemName: "dot.radiowaves.left.and.right")!) { [weak self] _ in self?.startRadio() }
now.updateNowPlayingButtons([like, radio])
```

The heart is `heart.fill` when `session.favorites.isFavorite(current.recordingId)`, rebuilt with the observation. `toggleLike` → `await session.favorites.toggle(track)`; `startRadio` → `QuickPlay.play(.radioFromCurrent)`. Up Next's rows come from `UpNextPreview.entries(session.player.queue)` (`PlayarrUI`; make what's needed `public`), at most the car's item limit, a tap `player.jump(to:)`.

**Step 6: `CarArtwork`**: `func image(_ art: CarArt, session: AccountSession) async -> UIImage?`: covers through `session.images.data(path, size: ImageCache.pixels(points: CPListItem.maximumImageSize.width, scale: carScale))` (the car screen's `traitCollection.displayScale` from the interface controller's `carTraitCollection`); mixes through `WidgetPublisher.Art.live(session:theme:).mixCover(mix)` (make it reachable, or factor the mix drawing out of `WidgetArt.swift` into a `public static func mixCoverImage(_:session:points:scale:)` both use); symbols `UIImage(systemName:)`. Load row images concurrently after the template is shown, never before.

**Step 7: Build** (`make -C apps/ios build`) → succeeds. Run the app on the simulator: the phone UI still works.

**Step 8: Try CarPlay on the iOS 26.1 Simulator.** Make a 26.1 iPhone (`xcrun simctl create "Playarr CarPlay" "iPhone 17 Pro" com.apple.CoreSimulator.SimRuntime.iOS-26-1`, or the newest device type the runtime allows), build for it (`make -C apps/ios build SIMULATOR_ID=<id>`), install, then Simulator → I/O → External Displays → CarPlay. Note in the plan's Progress whether the CarPlay screen shows Playarr without the entitlement (it may need `com.apple.developer.carplay-audio` in a Debug-only entitlements file: try that locally, never commit it to the Release entitlements). Take screenshots into `screenshots/carplay/` if it works.

**Step 9: Commit** ("CarPlay (plan 12): the car's scene and its four tabs built from CarCatalog through CarLibrary, a row playing through QuickPlay and opening Now Playing, lists pushed for Favorites, Playlists, Artists and Albums, the place kept when the same account's shelves change and the tabs rebuilt for a new one, Not signed in, covers loaded at the car's size after the screen shows; Now Playing with ♥ and Start radio, Up Next and the album's songs. Without the CarPlay entitlement, which Apple hasn't granted yet").

---

### Task 10: Widgets kept out of CarPlay where they only open the app

**Files:** `apps/ios/PlayarrWidgets/*.swift` (each `Widget`'s configuration).

iOS 26 shows widgets in CarPlay. Keep Quick play and Now Playing (they play without the phone). Jump back in and Made for you come only in medium and large, which CarPlay doesn't show; if the SDK offers `.disfavoredLocations([.carPlay], for: [...])`, apply it to any family of theirs that could appear there, and to nothing else. Check the SDK's `WidgetLocation` first (`grep -r "carPlay" $(xcrun --show-sdk-path --sdk iphonesimulator)/System/Library/Frameworks/WidgetKit.framework` or Xcode's docs); if there's no such location, skip this task and say so in Progress.

Build, commit ("Widgets that only open the app kept out of CarPlay").

---

### Task 11: Phase 2 docs and push

- `docs/ios/README.md`: a §5 paragraph "CarPlay (plan 12)": the scene, `CarController`, `CarCatalog`, `CarLibrary`, Now Playing's buttons, the entitlement not yet granted; §1's table: `Playarr/CarPlay/`, `Playarr/Siri/`, `PlayarrUI`'s `Car/` and `Siri/`.
- `docs/ios/conventions.md` §1: the CarPlay scene in `Info.plist`; the entitlement row says CarPlay audio comes once Apple grants it, and must not be added before.
- Device checklist: a "CarPlay (plan 12)" section: each tab, a cover playing, lists, Resume, Now Playing's ♥ and radio, Up Next, out of reach (airplane mode with downloads), switching accounts on the phone, Not signed in, Siri in the car.
- Plan 12's Progress: phase 2 built, what the 26.1 Simulator showed, what's left for phase 3.
- `docs/plans/open-items.md`: plan 12's line updated.

Run `make -C apps/ios test-packages` and `make -C apps/ios build`; commit ("Docs for plan 12's phase 2: …"); push.

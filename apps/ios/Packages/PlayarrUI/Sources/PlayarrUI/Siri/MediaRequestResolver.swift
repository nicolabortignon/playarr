import Foundation
import PlayarrAPI
import PlayarrPlayer

/// Plan 12's Siri table: what Siri heard → something to play. Never asks "which one?": the best match plays.
@MainActor
public struct MediaRequestResolver {
  let session: AccountSession
  /// What's downloaded to this device: the session's downloads unless a test says otherwise.
  let downloads: @MainActor () -> [PinnedDownload]

  public init(session: AccountSession, downloads: (@MainActor () -> [PinnedDownload])? = nil) {
    self.session = session
    self.downloads = downloads ?? { session.player.downloads.downloads }
  }

  static let favoriteWords: Set<SpokenName> = Set(
    ["favorites", "favourites", "my favorites", "my favourites", "hearts", "liked songs", "my likes"].map(SpokenName.init))

  /// Mood words → the mood mix's kind.
  static let moodWords: [(MixKind, [String])] = [
    (.chill, ["chill", "chill out", "chilled", "relax", "relaxing", "relaxed", "calm", "mellow"]),
    (.focus, ["focus", "concentrate", "concentration", "study", "studying", "work", "working"]),
    (.winddown, ["wind down", "sleep", "sleepy", "sleeping", "unwind", "bedtime"]),
    (.energy, ["energy", "energetic", "upbeat", "workout", "pump", "party", "boost"]),
  ]

  /// The words around a mood that don't name anything ("something to focus", "music with energy").
  static let fillerWords: Set<String> = [
    "something", "some", "music", "songs", "song", "tunes", "tracks", "stuff", "anything", "to", "with", "for", "me",
    "a", "an", "bit", "of", "more", "really", "very", "little", "help", "get",
  ]

  public func resolve(_ request: MediaRequest) async throws(QuickPlay.Failure) -> QuickPlay.Choice {
    if request.moreLikeThis { return .radioFromCurrent }
    let shuffle = request.shuffle ?? false
    if let name = request.name, Self.favoriteWords.contains(SpokenName(name)) { return .favorites(shuffle: shuffle) }
    if request.namesNothing { return .feelingLucky }

    // Mixes and playlists that can't be had count as none.
    let mixes = await loadedMixes()
    if let name = request.name, request.kind == .unspecified || request.kind == .playlist,
      let mix = mixes.first(where: { SpokenName($0.title) == SpokenName(name) }) {
      return .mix(key: mix.key, title: mix.title)
    }
    let mood = Self.mood(in: request)
    let moodMix = mood.flatMap { mood in mixes.first { $0.kind == mood.kind } }.map { QuickPlay.Choice.mix(key: $0.key, title: $0.title) }
    if let mood, !mood.bare, let moodMix { return moodMix }

    let found: Matches
    do {
      found = try await fromLibrary(request, shuffle: shuffle)
    } catch {
      if let choice = Self.match(request, in: downloads()) { return choice }
      throw QuickPlay.failure(error)
    }
    if let exact = found.exact { return exact }
    // A mood word alone ("Play Focus") is the mood unless something's called that.
    if let moodMix { return moodMix }
    if let near = found.near { return near }
    throw .notFound(request.name ?? request.album ?? request.artist ?? "that")
  }

  /// The mood asked for: one Siri heard as a mood (any kind said), or a name made only of mood words with nothing else
  /// named. `bare` when the name is the mood word alone, with nothing around it ("Focus", not "something to focus"):
  /// that could be a song's name too, so it gives way to an exact one.
  static func mood(in request: MediaRequest) -> (kind: MixKind, bare: Bool)? {
    let heard = request.moods.map(SpokenName.init)
    if let kind = moodWords.first(where: { _, words in words.contains { word in heard.contains { $0.contains(SpokenName(word)) } } })?.0 {
      return (kind, false)
    }
    guard request.kind == .unspecified, let name = request.name else { return nil }
    let words = SpokenName(name).words.split(separator: " ").map(String.init)
    let named = words.filter { !fillerWords.contains($0) }
    guard !named.isEmpty else { return nil }
    // What's left must be mood words and nothing else, the longest phrases taken first.
    var rest = " \(named.joined(separator: " ")) "
    var kind: MixKind?
    let phrases = moodWords.flatMap { kind, words in words.map { (kind, " \(SpokenName($0).words) ") } }.sorted { $0.1.count > $1.1.count }
    for (phraseKind, phrase) in phrases where rest.contains(phrase) {
      rest = rest.replacingOccurrences(of: phrase, with: " ")
      kind = kind ?? phraseKind
    }
    guard let kind, rest.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    return (kind, named.count == words.count)
  }

  /// What the library has: an exact match by the table's order, and the first near one.
  struct Matches {
    var exact: QuickPlay.Choice?
    var near: QuickPlay.Choice?
  }

  /// The server's search, then the account's playlists. Throws when the search can't be had.
  private func fromLibrary(_ request: MediaRequest, shuffle: Bool) async throws -> Matches {
    let query = request.name ?? request.album ?? request.artist ?? ""
    let results = try await session.api.send(API.Search.library(query))
    let artist = request.artist.map(SpokenName.init)
    let byArtist: (String) -> Bool = { name in artist.map { SpokenName(name) == $0 } ?? true }
    let albums = results.albums.filter { byArtist($0.artistName) }
    let tracks = results.tracks.filter { byArtist($0.artistName) }
    let said = SpokenName(query)
    let albumChoice: (Album) -> QuickPlay.Choice = { .album(id: $0.id, title: $0.title, artist: $0.artistName, shuffle: shuffle) }
    let artistChoice: (Artist) -> QuickPlay.Choice = { .artist(id: $0.id, name: $0.name) }
    let exactArtist = results.artists.first { SpokenName($0.name) == said }
    let exactAlbum = albums.first { SpokenName($0.title) == said }
    let exactTrack = tracks.first { SpokenName($0.title) == said }

    switch request.kind {
    case .artist: return Matches(exact: (exactArtist ?? results.artists.first).map(artistChoice))
    case .album: return Matches(exact: (exactAlbum ?? albums.first).map(albumChoice))
    case .song: return Matches(exact: (exactTrack ?? tracks.first).map { .song($0) })
    case .playlist: return Matches(exact: await playlist(named: said, shuffle: shuffle))
    case .unspecified:
      // Siri often fills only the artist ("Play Portishead") or only the album.
      if request.name == nil, request.album == nil, let found = exactArtist ?? results.artists.first {
        return Matches(exact: artistChoice(found))
      }
      if request.name == nil, let found = exactAlbum ?? albums.first { return Matches(exact: albumChoice(found)) }
      let near = results.artists.first.map(artistChoice) ?? albums.first.map(albumChoice) ?? tracks.first.map { .song($0) }
      if let found = exactArtist { return Matches(exact: artistChoice(found)) }
      if let found = exactAlbum { return Matches(exact: albumChoice(found)) }
      if let found = exactTrack { return Matches(exact: .song(found)) }
      return Matches(exact: await playlist(named: said, shuffle: shuffle), near: near)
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

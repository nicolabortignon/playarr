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

  /// Plays `choice` on the signed-in account; a failure's text is what Siri or the car says. With the server out of
  /// reach, a mix, album, playlist or Favorites downloaded to this device plays from the download.
  public func play(_ choice: Choice) async throws(Failure) {
    do {
      try await start(choice)
    } catch {
      guard error == .unreachable, let (key, shuffle) = Self.downloaded(choice),
        let pin = downloads().first(where: { $0.key == key }), !pin.tracks.isEmpty
      else { throw error }
      try signedIn().player.play(pin.tracks, source: PlaySource(label: pin.title, href: pin.href), shuffle: shuffle)
    }
  }

  /// The download that stands in for `choice` out of reach (`PinnedDownload.Key`), and whether it plays shuffled.
  static func downloaded(_ choice: Choice) -> (key: String, shuffle: Bool)? {
    switch choice {
    case .mix(let key, _): (PinnedDownload.Key.mix(key), false)
    case .album(let id, _, _, let shuffle): (PinnedDownload.Key.album(id), shuffle)
    case .playlist(let id, _, let shuffle): (PinnedDownload.Key.playlist(id), shuffle)
    case .favorites(let shuffle): (PinnedDownload.Key.favorites, shuffle)
    default: nil
    }
  }

  private func start(_ choice: Choice) async throws(Failure) {
    switch choice {
    case .feelingLucky: try await feelingLucky()
    case .favorites(let shuffle): try await playFavorites(shuffle: shuffle)
    case .mix(let key, _): try await playMix(key)
    case .album(let id, _, _, let shuffle): try await playAlbum(id, shuffle: shuffle)
    case .artist(let id, let name):
      let session = try signedIn()
      let tracks = try await ask(session) { try await $0.send(API.Library.artistTracks(id: id)) }
      guard !tracks.isEmpty else { throw .notFound(name) }
      session.player.play(tracks, source: PlaySource(label: name, href: "/artists/\(id)"), shuffle: true)
    case .song(let track):
      try await playRadio(signedIn(), from: track)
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
    case .resume: try playing().setPlaying(true)
    }
  }
}

import Foundation
import PlayarrAPI
import PlayarrPlayer

/// What the Shortcuts actions and Siri do ("Play my Favorites", "Feeling lucky", "Start radio from the current
/// song"): the same as the buttons in the app, on the signed-in account. The App Intents in the app target call
/// these and say the error's text when one fails; Home's Feeling lucky calls it too.
@MainActor
public struct QuickPlay {
  public enum Failure: Error, Equatable, LocalizedError {
    case signedOut
    case noFavorites
    case nothingPlaying
    /// The library has nothing to pick from yet.
    case emptyLibrary
    /// A download asked for (Siri, the car's Downloads) isn't on this device.
    case notDownloaded
    /// What Siri heard isn't in the library, or a playlist has no songs left in it.
    case notFound(String)
    /// The server's out of reach and nothing downloaded answers.
    case unreachable
    case server(String)

    public var errorDescription: String? {
      switch self {
      case .signedOut: "Open Playarr and sign in first."
      case .noFavorites: "No hearts yet."
      case .nothingPlaying: "Nothing playing."
      case .emptyLibrary: "Nothing to play yet: add some music to the library first."
      case .notDownloaded: "Not downloaded on this device."
      case .notFound(let name): "Couldn’t find \(name) in your library."
      case .unreachable: "Can’t reach your server."
      case .server(let message): message
      }
    }
  }

  let session: AccountSession?
  /// What's downloaded to this device: the session's downloads unless a test says otherwise.
  let downloads: @MainActor () -> [PinnedDownload]

  public init(session: AccountSession?, downloads: (@MainActor () -> [PinnedDownload])? = nil) {
    self.session = session
    self.downloads = downloads ?? { session?.player.downloads.downloads ?? [] }
  }

  /// Favorites, in order unless `shuffle`, as the Favorites page's Play and Shuffle.
  public func playFavorites(shuffle: Bool = false) async throws(Failure) {
    let session = try signedIn()
    let favorites = try await ask(session) { try await $0.send(API.Favorites.list()) }
    guard !favorites.isEmpty else { throw .noFavorites }
    session.player.play(favorites.map(\.track), source: PlaySource(label: "Favorites", href: "/favorites"), shuffle: shuffle)
  }

  /// Home's Feeling lucky: 15 songs put together on the server now, starting from one that suits the hour; `mix`, the
  /// songs when the button asked for them ahead (`NextLucky`), else they're asked for now (apps/web/src/player/actions.ts
  /// `feelingLucky(mix)`). The songs it plays.
  @discardableResult
  public func feelingLucky(_ mix: Task<LuckyMix, any Error>? = nil) async throws(Failure) -> [Track] {
    let session = try signedIn()
    let lucky = try await ask(session) { api in
      if let mix { return try await mix.value }
      return try await api.send(API.Mixes.lucky())
    }
    guard !lucky.tracks.isEmpty else { throw .emptyLibrary }
    session.player.play(lucky.tracks, source: PlaySource(label: "Feeling lucky · \(lucky.subtitle)", href: "/"))
    return lucky.tracks
  }

  /// The song playing, then songs like it ("<title> radio").
  public func startRadio() async throws(Failure) {
    let session = try signedIn()
    guard let track = session.player.queue.currentTrack else { throw .nothingPlaying }
    try await playRadio(session, from: track)
  }

  /// `track`, then songs like it; unlike the app's Start radio, a failure is thrown, for Siri or the car to say.
  func playRadio(_ session: AccountSession, from track: Track) async throws(Failure) {
    do {
      try await session.player.playRadio(from: track)
    } catch {
      throw Self.failure(error)
    }
  }

  /// An album from the start, as its page's Play (a widget's Jump back in), or shuffled.
  public func playAlbum(_ id: Int, shuffle: Bool = false) async throws(Failure) {
    let session = try signedIn()
    let album = try await ask(session) { try await $0.send(API.Library.album(id: id)) }
    session.player.play(album.tracks, source: PlaySource(label: album.title, href: "/albums/\(id)"), shuffle: shuffle)
  }

  /// A mix from the start, as its page's Play (a widget's Made for you).
  public func playMix(_ key: String) async throws(Failure) {
    let session = try signedIn()
    let mix = try await ask(session) { try await $0.send(API.Mixes.get(key: key)) }
    session.player.play(mix.tracks, source: PlaySource(label: mix.title, href: "/mixes/\(key)"))
  }

  /// The Now Playing widget's buttons: play or pause, the next song, the one before.
  public func togglePlay() throws(Failure) { try playing().togglePlay() }
  public func next() throws(Failure) { try playing().next() }
  public func previous() throws(Failure) { try playing().previous() }

  func playing() throws(Failure) -> Player {
    let session = try signedIn()
    guard session.player.queue.currentTrack != nil else { throw .nothingPlaying }
    return session.player
  }

  func signedIn() throws(Failure) -> AccountSession {
    guard let session else { throw .signedOut }
    return session
  }

  func ask<T: Sendable>(_ session: AccountSession, _ call: @Sendable (any APISending) async throws -> T) async throws(Failure) -> T {
    do {
      return try await call(session.api)
    } catch {
      throw Self.failure(error)
    }
  }

  /// What a failed call says: the server out of reach, or the server's own reason.
  static func failure(_ error: any Error) -> Failure {
    error as? APIError == .offline ? .unreachable : .server(error.localizedDescription)
  }
}

import Intents
import PlayarrAPI
import PlayarrUI

/// "Add this to <playlist>" adds the song playing to that playlist; with no playlist named, or Favorites named, to
/// Favorites (plan 12).
final class AddMediaHandler: NSObject, INAddMediaIntentHandling {
  /// Where the song goes, as plain values.
  enum Destination: Sendable, Equatable {
    case favorites
    case playlist(PlaylistSummary)
    /// A playlist by that name the account can't add to (someone else's, not collaborative).
    case notEditable
    case notFound
  }

  func resolveMediaItems(for intent: INAddMediaIntent) async -> [INAddMediaMediaItemResolutionResult] {
    switch await MediaAffinityHandler.playing() {
    case .success(let track): [.success(with: MediaAffinityHandler.item(track))]
    case .failure(.signedOut): [.unsupported(forReason: .loginRequired)]
    case .failure: [.unsupported()]
    }
  }

  func resolveMediaDestination(for intent: INAddMediaIntent) async -> INAddMediaMediaDestinationResolutionResult {
    // A destination can't say "sign in" (its reasons are about playlists only): the media items do.
    switch await Self.destination(Self.playlistName(intent)) {
    case .favorites: .success(with: .library)
    case .playlist(let playlist): .success(with: .playlist(playlist.name))
    case .notEditable: .unsupported(forReason: .playlistNotEditable)
    case .notFound: .unsupported(forReason: .playlistNameNotFound)
    case nil: .unsupported()
    }
  }

  func handle(intent: INAddMediaIntent) async -> INAddMediaIntentResponse {
    let code = await Self.add(to: Self.playlistName(intent))
    if code != .success { Log.player.notice("Siri couldn't add the song playing: \(code.rawValue, privacy: .public)") }
    return INAddMediaIntentResponse(code: code, userActivity: nil)
  }

  /// The playlist named, nil for the library (Favorites) or none said.
  static func playlistName(_ intent: INAddMediaIntent) -> String? {
    guard case .playlist(let name) = intent.mediaDestination else { return nil }
    return name
  }

  /// Where `name` says on the account listening; nil while signed out.
  @MainActor
  static func destination(_ name: String?) async -> Destination? {
    guard let session = AppModelHolder.session() else { return nil }
    return await destination(name, in: session)
  }

  /// The playlist called `name` among the session's (loaded if need be); Favorites when none's named, or when Favorites
  /// is ("Add this to my favorites") and no playlist the account can add to is called that.
  @MainActor
  static func destination(_ name: String?, in session: AccountSession) async -> Destination {
    guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .favorites }
    if session.playlists.playlists == nil { await session.playlists.load() }
    if let playlist = MediaRequestResolver.playlist(named: name, in: session.playlists.addable) { return .playlist(playlist) }
    if MediaRequestResolver.namesFavorites(name) { return .favorites }
    return MediaRequestResolver.playlist(named: name, in: session.playlists.playlists ?? []) == nil ? .notFound : .notEditable
  }

  /// Adds the song playing where `name` says, on the one session it looked in.
  @MainActor
  static func add(to name: String?) async -> INAddMediaIntentResponseCode {
    guard let session = AppModelHolder.session() else { return .failureRequiringAppLaunch }
    guard let track = session.player.queue.currentTrack else { return .failure }
    switch await destination(name, in: session) {
    case .favorites:
      await session.favorites.set(track, favorite: true)
      return session.favorites.isFavorite(track.recordingId) ? .success : .failure
    case .playlist(let playlist):
      return await session.playlists.add([track], to: playlist.id) == nil ? .failure : .success
    case .notEditable, .notFound: return .failure
    }
  }
}

import Intents
import PlayarrAPI
import PlayarrUI

/// "Add this to <playlist>" adds the song playing to that playlist; with no playlist named, to Favorites (plan 12).
final class AddMediaHandler: NSObject, INAddMediaIntentHandling {
  /// Where the song goes, as plain values.
  enum Destination: Sendable, Equatable {
    case favorites
    case playlist(PlaylistSummary)
    /// A playlist by that name the account can't add to (someone else's, not collaborative).
    case notEditable
    case notFound
    case signedOut
  }

  func resolveMediaItems(for intent: INAddMediaIntent) async -> [INAddMediaMediaItemResolutionResult] {
    guard let track = await MediaAffinityHandler.playing() else { return [.unsupported()] }
    return [.success(with: MediaAffinityHandler.item(track))]
  }

  func resolveMediaDestination(for intent: INAddMediaIntent) async -> INAddMediaMediaDestinationResolutionResult {
    switch await Self.destination(Self.playlistName(intent)) {
    case .favorites: .success(with: .library)
    case .playlist(let playlist): .success(with: .playlist(playlist.name))
    case .notEditable: .unsupported(forReason: .playlistNotEditable)
    case .notFound: .unsupported(forReason: .playlistNameNotFound)
    case .signedOut: .unsupported()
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

  /// The playlist called `name` among the account's (loaded if need be), or Favorites when none's named.
  @MainActor
  static func destination(_ name: String?) async -> Destination {
    let model = AppModelHolder.model
    model?.syncSession()
    guard let session = model?.session else { return .signedOut }
    guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .favorites }
    if session.playlists.playlists == nil { await session.playlists.load() }
    if let playlist = MediaRequestResolver.playlist(named: name, in: session.playlists.addable) { return .playlist(playlist) }
    return MediaRequestResolver.playlist(named: name, in: session.playlists.playlists ?? []) == nil ? .notFound : .notEditable
  }

  /// Adds the song playing where `name` says.
  @MainActor
  static func add(to name: String?) async -> INAddMediaIntentResponseCode {
    let destination = await destination(name)
    guard let session = AppModelHolder.model?.session else { return .failureRequiringAppLaunch }
    guard let track = session.player.queue.currentTrack else { return .failure }
    switch destination {
    case .favorites:
      await session.favorites.set(track, favorite: true)
      return session.favorites.isFavorite(track.recordingId) ? .success : .failure
    case .playlist(let playlist):
      return await session.playlists.add([track], to: playlist.id) == nil ? .failure : .success
    case .notEditable, .notFound: return .failure
    case .signedOut: return .failureRequiringAppLaunch
    }
  }
}

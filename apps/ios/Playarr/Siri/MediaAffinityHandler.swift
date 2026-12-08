import Intents
import PlayarrAPI
import PlayarrUI

/// "I like this song" hearts the song playing; "I don't like this" takes the heart off (plan 12).
final class MediaAffinityHandler: NSObject, INUpdateMediaAffinityIntentHandling {
  func resolveMediaItems(for intent: INUpdateMediaAffinityIntent) async -> [INUpdateMediaAffinityMediaItemResolutionResult] {
    switch await Self.playing() {
    case .success(let track): [.success(with: Self.item(track))]
    case .failure(.signedOut): [.unsupported(forReason: .loginRequired)]
    case .failure: [.unsupported()]
    }
  }

  func resolveAffinityType(for intent: INUpdateMediaAffinityIntent) async -> INMediaAffinityTypeResolutionResult {
    switch intent.affinityType {
    case .like, .dislike: .success(with: intent.affinityType)
    default: .unsupported()
    }
  }

  func handle(intent: INUpdateMediaAffinityIntent) async -> INUpdateMediaAffinityIntentResponse {
    let code: INUpdateMediaAffinityIntentResponseCode
    switch intent.affinityType {
    case .like, .dislike: code = await Self.heart(intent.affinityType == .like)
    default: code = .failure
    }
    if code != .success { Log.player.notice("Siri couldn't change Favorites: \(code.rawValue, privacy: .public)") }
    return INUpdateMediaAffinityIntentResponse(code: code, userActivity: nil)
  }

  /// The song playing on the account listening: `.signedOut` or `.nothingPlaying` when there's none.
  @MainActor
  static func playing() -> Result<Track, QuickPlay.Failure> {
    guard let session = AppModelHolder.session() else { return .failure(.signedOut) }
    guard let track = session.player.queue.currentTrack else { return .failure(.nothingPlaying) }
    return .success(track)
  }

  /// Hearts the song playing, or takes the heart off; a failure when the server didn't take it.
  @MainActor
  static func heart(_ favorite: Bool) async -> INUpdateMediaAffinityIntentResponseCode {
    guard let session = AppModelHolder.session() else { return .failureRequiringAppLaunch }
    guard let track = session.player.queue.currentTrack else { return .failure }
    await session.favorites.set(track, favorite: favorite)
    // A change the server refused is put back (and toasted in the app).
    return session.favorites.isFavorite(track.recordingId) == favorite ? .success : .failure
  }

  static func item(_ track: Track) -> INMediaItem {
    INMediaItem(identifier: "song:\(track.recordingId)", title: track.title, type: .song, artwork: nil, artist: track.artistName)
  }
}

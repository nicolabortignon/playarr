import Intents
import PlayarrAPI
import PlayarrUI

/// "I like this song" hearts the song playing; "I don't like this" takes the heart off (plan 12).
final class MediaAffinityHandler: NSObject, INUpdateMediaAffinityIntentHandling {
  func resolveMediaItems(for intent: INUpdateMediaAffinityIntent) async -> [INUpdateMediaAffinityMediaItemResolutionResult] {
    guard let track = await Self.playing() else { return [.unsupported()] }
    return [.success(with: Self.item(track))]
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

  /// The song playing on the account listening.
  @MainActor
  static func playing() -> Track? {
    let model = AppModelHolder.model
    model?.syncSession()
    return model?.session?.player.queue.currentTrack
  }

  /// Hearts the song playing, or takes the heart off; a failure when the server didn't take it.
  @MainActor
  static func heart(_ favorite: Bool) async -> INUpdateMediaAffinityIntentResponseCode {
    let model = AppModelHolder.model
    model?.syncSession()
    guard let session = model?.session else { return .failureRequiringAppLaunch }
    guard let track = session.player.queue.currentTrack else { return .failure }
    await session.favorites.set(track, favorite: favorite)
    // A change the server refused is put back (and toasted in the app).
    return session.favorites.isFavorite(track.recordingId) == favorite ? .success : .failure
  }

  static func item(_ track: Track) -> INMediaItem {
    INMediaItem(identifier: "song:\(track.recordingId)", title: track.title, type: .song, artwork: nil, artist: track.artistName)
  }
}

import Intents
import PlayarrAPI
import PlayarrUI

/// "Play … on Playarr": resolved by plan 12's rules (`MediaRequestResolver`), played in the app's process. SiriKit
/// calls it off the main actor; what touches the model hops there with Sendable values only.
final class PlayMediaHandler: NSObject, INPlayMediaIntentHandling {
  func resolveMediaItems(for intent: INPlayMediaIntent) async -> [INPlayMediaMediaItemResolutionResult] {
    switch await Self.choose(MediaRequest(intent)) {
    case .success(let choice): return [.success(with: Self.item(choice))]
    case .failure(let failure):
      Self.log(failure, resolving: true)
      return [Self.unsupported(failure)]
    }
  }

  func handle(intent: INPlayMediaIntent) async -> INPlayMediaIntentResponse {
    // Resolved again: cheap, the second time's answers come from the caches.
    let failure: QuickPlay.Failure?
    switch await Self.choose(MediaRequest(intent)) {
    case .success(let choice): failure = await Self.play(choice)
    case .failure(let reason): failure = reason
    }
    guard let failure else { return INPlayMediaIntentResponse(code: .success, userActivity: nil) }
    Self.log(failure, resolving: false)
    return INPlayMediaIntentResponse(code: failure == .signedOut ? .failureRequiringAppLaunch : .failure, userActivity: nil)
  }

  /// What plays for `request` on the account listening.
  @MainActor
  static func choose(_ request: MediaRequest) async -> Result<QuickPlay.Choice, QuickPlay.Failure> {
    let model = AppModelHolder.model
    model?.syncSession()
    guard let session = model?.session else { return .failure(.signedOut) }
    do {
      return .success(try await MediaRequestResolver(session: session).resolve(request))
    } catch {
      return .failure(error)
    }
  }

  /// Plays `choice`; why not when it can't.
  @MainActor
  static func play(_ choice: QuickPlay.Choice) async -> QuickPlay.Failure? {
    let model = AppModelHolder.model
    model?.syncSession()
    do {
      try await QuickPlay(session: model?.session).play(choice)
      return nil
    } catch {
      return error
    }
  }

  /// Why Siri can't play it: signed out asks to sign in, out of reach says the service is unavailable.
  static func unsupported(_ failure: QuickPlay.Failure) -> INPlayMediaMediaItemResolutionResult {
    switch failure {
    case .signedOut: .unsupported(forReason: .loginRequired)
    case .unreachable: .unsupported(forReason: .serviceUnavailable)
    default: .unsupported()
    }
  }

  /// What Siri says it's playing.
  static func item(_ choice: QuickPlay.Choice) -> INMediaItem {
    let type: INMediaItemType =
      switch choice {
      case .album: .album
      case .artist: .artist
      case .song: .song
      case .playlist, .mix, .favorites, .download: .playlist
      case .radioFromCurrent: .algorithmicRadioStation
      case .feelingLucky, .resume: .music
      }
    let spoken = choice.spoken
    return INMediaItem(identifier: identifier(choice), title: spoken.title, type: type, artwork: nil, artist: spoken.artist)
  }

  /// A stable id for what plays: its kind and its id on the server, never a title.
  static func identifier(_ choice: QuickPlay.Choice) -> String {
    switch choice {
    case .feelingLucky: "lucky"
    case .favorites: "favorites"
    case .mix(let key, _): "mix:\(key)"
    case .album(let id, _, _, _): "album:\(id)"
    case .artist(let id, _): "artist:\(id)"
    case .song(let track): "song:\(track.recordingId)"
    case .playlist(let id, _, _): "playlist:\(id)"
    case .download(let key, _, _): "download:\(key)"
    case .radioFromCurrent: "radio"
    case .resume: "resume"
    }
  }

  /// The failure's kind only: names Siri heard and the server's messages stay out of the logs.
  static func log(_ failure: QuickPlay.Failure, resolving: Bool) {
    let reason =
      switch failure {
      case .signedOut: "signed out"
      case .noFavorites: "no favorites"
      case .nothingPlaying: "nothing playing"
      case .emptyLibrary: "empty library"
      case .notDownloaded: "not downloaded"
      case .notFound: "not found"
      case .unreachable: "unreachable"
      case .server: "server error"
      }
    Log.player.notice("Siri couldn't \(resolving ? "find" : "play", privacy: .public) what was asked: \(reason, privacy: .public)")
  }
}

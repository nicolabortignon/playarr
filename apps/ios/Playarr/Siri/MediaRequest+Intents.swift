import Intents
import PlayarrUI

extension MediaRequest {
  /// `INPlayMediaIntent`'s search as plan 12's request.
  init(_ intent: INPlayMediaIntent) {
    let search = intent.mediaSearch
    self.init(
      kind: Self.kind(of: search), name: search?.mediaName, artist: search?.artistName, album: search?.albumName,
      moods: search?.moodNames ?? [], shuffle: intent.playShuffled, moreLikeThis: search?.reference == .currentlyPlaying)
  }

  /// The kind Siri heard. Songs with no song named are the album's or the artist's ("Play songs by Portishead": the
  /// artist shuffled, not one song of theirs).
  private static func kind(of search: INMediaSearch?) -> Kind {
    switch search?.mediaType {
    case .song:
      if named(search?.mediaName) { return .song }
      if named(search?.albumName) { return .album }
      if named(search?.artistName) { return .artist }
      return .song
    case .album: return .album
    case .artist: return .artist
    case .playlist: return .playlist
    default: return .unspecified
    }
  }

  private static func named(_ text: String?) -> Bool {
    !(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
  }
}

import PlayarrAPI

/// The names Siri should know for the account listening (plan 12): its playlists' and mixes' names, so it hears
/// "Pulled from the crates" as a name. Set again on switching accounts, cleared on signing out. `set` is
/// `INVocabulary`'s in the app (`.mediaPlaylistTitle`); tests record it.
@MainActor
public final class SiriNames {
  private let set: @MainActor ([String]) -> Void
  /// How many times it was told who's listening, so an account's names that come slowly can't follow the next one's.
  private var told = 0

  public init(set: @escaping @MainActor ([String]) -> Void) {
    self.set = set
  }

  /// Gives Siri `session`'s names, asking the server for its playlists and mixes if the session has none yet; nil
  /// clears them.
  public func update(session: AccountSession?) async {
    told += 1
    let told = told
    guard let session else { return set([]) }
    if session.playlists.playlists == nil { await session.playlists.load() }
    if session.mixes.mixes == nil { await session.mixes.load() }
    guard told == self.told else { return }
    set(Self.names(playlists: session.playlists.playlists ?? [], mixes: session.mixes.mixes ?? []))
  }

  /// The playlists' names then the mixes', each once.
  static func names(playlists: [PlaylistSummary], mixes: [MixSummary]) -> [String] {
    var seen = Set<String>()
    return (playlists.map(\.name) + mixes.map(\.title)).filter { seen.insert($0).inserted }
  }
}

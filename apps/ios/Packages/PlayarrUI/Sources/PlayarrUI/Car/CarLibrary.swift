import Foundation
import PlayarrAPI
import PlayarrPlayer

/// What the car's screens show, fetched through the session's `QueryCache` and stores with Home's keys, so the car and
/// the phone share answers (plan 12).
@MainActor
public struct CarLibrary {
  let session: AccountSession

  public init(session: AccountSession) {
    self.session = session
  }

  /// The tabs' shelves. Both album shelves are asked of the server each time (one request with Home's, if it's asking
  /// too): the server is reachable when either answers now, whatever is kept from before, so a car whose server has
  /// gone says so rather than offering albums it can't play. A shelf that didn't answer while the other did shows
  /// what's kept for it. Mixes are asked for only when the server answered.
  public func shelves() async -> CarShelves {
    let api = session.api
    let queries = session.queries
    // In sequence: `async let` would send the main actor's state across.
    let heard = try? await queries.fetch(.recentAlbums) { try await api.send(API.Library.recentAlbums()) }
    let added = try? await queries.fetch(.albums(.added, limit: 14)) { try await api.send(API.Library.albums(sort: .added, limit: 14)) }
    let reachable = heard != nil || added != nil
    if reachable { await session.mixes.load() }
    let queue = session.player.queue
    return CarShelves(
      reachable: reachable, current: queue.currentTrack, playing: queue.playing,
      heardLately: heard ?? queries.cached(.recentAlbums, as: [Album].self)?.value ?? [],
      recentlyAdded: added ?? queries.cached(.albums(.added, limit: 14), as: [Album].self)?.value ?? [],
      mixes: session.mixes.mixes ?? [], downloads: session.player.downloads.downloads)
  }

  /// The tabs' shelves from what's kept, asking the server nothing: what the car shows the moment it connects, until
  /// `shelves()` answers. Taken as reachable, since nothing has said otherwise yet.
  public func keptShelves() async -> CarShelves {
    let queries = session.queries
    let queue = session.player.queue
    let heard = await queries.kept(.recentAlbums, as: [Album].self)?.value
    let added = await queries.kept(.albums(.added, limit: 14), as: [Album].self)?.value
    return CarShelves(
      current: queue.currentTrack, playing: queue.playing, heardLately: heard ?? [], recentlyAdded: added ?? [],
      mixes: session.mixes.mixes ?? [], downloads: session.player.downloads.downloads)
  }

  /// The account's playlists, as the phone's Playlists has them (asked for when nothing's there yet).
  public func playlists() async -> [PlaylistSummary] {
    if session.playlists.playlists == nil { await session.playlists.load() }
    return session.playlists.playlists ?? []
  }

  /// Artists A to Z, with Home's and Artists' key.
  public func artists() async throws -> [Artist] {
    let api = session.api
    return try await answer(.artists) { try await api.send(API.Library.artists()) }
  }

  /// The albums added lately, newest first, with Home's key when `limit` is Home's (14).
  public func albums(limit: Int) async throws -> [Album] {
    let api = session.api
    return try await answer(.albums(.added, limit: limit)) { try await api.send(API.Library.albums(sort: .added, limit: limit)) }
  }

  /// An artist's page, with the phone's key.
  public func artist(_ id: Int) async throws -> ArtistDetail {
    let api = session.api
    return try await answer(.artist(id)) { try await api.send(API.Library.artist(id: id)) }
  }

  /// As a page's `Query` loads: what's kept when it's fresh, else the server's answer, else (the server out of reach)
  /// what's kept however old; throws only when there's nothing to show.
  private func answer<T: Codable & Sendable>(_ key: QueryKey, _ load: @escaping @Sendable () async throws -> T) async throws -> T {
    let queries = session.queries
    let kept = await queries.kept(key, as: T.self)?.value
    if let kept, !queries.isStale(key, after: QueryCache.defaultStaleAfter) { return kept }
    do {
      return try await queries.fetch(key, load)
    } catch {
      guard let kept else { throw error }
      return kept
    }
  }
}

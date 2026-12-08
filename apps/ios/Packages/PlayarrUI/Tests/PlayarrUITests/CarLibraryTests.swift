import Foundation
import PlayarrAPI
import PlayarrPlayer
import Testing
@testable import PlayarrUI

/// Plan 12's `CarLibrary`: the car's shelves and lists through the session's caches, with Home's keys.
@MainActor @Suite struct CarLibraryTests {
  @Test func shelvesFromTheServer() async {
    let session = demoSession()
    let shelves = await CarLibrary(session: session).shelves()
    #expect(shelves.reachable)
    #expect(shelves.heardLately == Demo.albums)
    #expect(!shelves.recentlyAdded.isEmpty)
    #expect(shelves.mixes == [Demo.mix])
  }

  @Test func outOfReach() async {
    let shelves = await CarLibrary(session: demoSession(api: OfflineAPI())).shelves()
    #expect(!shelves.reachable)
    #expect(shelves.heardLately.isEmpty)
    #expect(shelves.recentlyAdded.isEmpty)
  }

  /// Shelves kept from before don't make the server reachable: the car asks it each time, and says it can't be
  /// reached when neither album shelf answers now.
  @Test func outOfReachWithShelvesKept() async {
    let api = FakeAPI.demoLibrary()
    let car = CarLibrary(session: demoSession(api: api))
    #expect(await car.shelves().reachable)
    api.fail(.get, "/api/albums", with: APIError.offline)
    api.fail(.get, "/api/plays/recent-albums", with: APIError.offline)
    api.fail(.get, "/api/mixes", with: APIError.offline)
    let shelves = await car.shelves()
    #expect(!shelves.reachable)
    #expect(api.calls(.get, "/api/albums").count == 2)
    #expect(api.calls(.get, "/api/plays/recent-albums").count == 2)
  }

  @Test func oneAlbumShelfAnsweringIsEnough() async {
    let api = FakeAPI.demoLibrary()
    api.fail(.get, "/api/plays/recent-albums", with: APIError.offline)
    let shelves = await CarLibrary(session: demoSession(api: api)).shelves()
    #expect(shelves.reachable)
    #expect(shelves.heardLately.isEmpty)
    #expect(!shelves.recentlyAdded.isEmpty)
  }

  @Test func outOfReachDoesNotAskForMixes() async {
    let api = FakeAPI.demoLibrary()
    api.fail(.get, "/api/albums", with: APIError.offline)
    api.fail(.get, "/api/plays/recent-albums", with: APIError.offline)
    _ = await CarLibrary(session: demoSession(api: api)).shelves()
    #expect(api.calls(.get, "/api/mixes").isEmpty)
  }

  @Test func shelvesCarryWhatsPlayingAndTheDownloads() async {
    let session = demoSession()
    session.player.play(Demo.mezzanineTracks)
    let shelves = await CarLibrary(session: session).shelves()
    #expect(shelves.current == session.player.queue.currentTrack)
    #expect(shelves.current != nil)
    #expect(shelves.playing == session.player.queue.playing)
    #expect(shelves.downloads == session.player.downloads.downloads)
  }

  /// What the car shows the moment it connects: what Home and the car were last told, without a request.
  @Test func keptShelvesAskNothing() async {
    let api = FakeAPI.demoLibrary()
    let session = demoSession(api: api)
    let car = CarLibrary(session: session)
    let before = api.calls.count
    let none = await car.keptShelves()
    #expect(none.reachable)
    #expect(none.heardLately.isEmpty)
    #expect(none.recentlyAdded.isEmpty)
    #expect(api.calls.count == before)
    let fetched = await car.shelves()
    let asked = api.calls.count
    let kept = await car.keptShelves()
    #expect(kept.heardLately == fetched.heardLately)
    #expect(kept.recentlyAdded == fetched.recentlyAdded)
    #expect(kept.mixes == fetched.mixes)
    #expect(api.calls.count == asked)
  }

  @Test func theListsShareTheSessionsCache() async throws {
    let api = FakeAPI.demoLibrary()
    let session = demoSession(api: api)
    let car = CarLibrary(session: session)
    let first = try await car.artists()
    let second = try await car.artists()
    #expect(first == Demo.artists)
    #expect(second == first)
    #expect(api.calls.filter { $0.path == "/api/artists" }.count == 1)
  }

  /// Home asked with the same keys: the car's lists come from its answers.
  @Test func homesAnswersServeTheCar() async throws {
    let api = FakeAPI.demoLibrary()
    let session = demoSession(api: api)
    await HomeModel(session: session).load()
    let albumsAsked = api.calls(.get, "/api/albums").count
    let car = CarLibrary(session: session)
    _ = try await car.artists()
    _ = try await car.albums(limit: 14)
    #expect(api.calls(.get, "/api/artists").count == 1)
    #expect(api.calls(.get, "/api/albums").count == albumsAsked)
  }

  @Test func aStaleListIsAskedAgain() async throws {
    let api = FakeAPI.demoLibrary()
    let session = demoSession(api: api)
    let car = CarLibrary(session: session)
    _ = try await car.artists()
    session.queries.invalidate("artists")
    _ = try await car.artists()
    #expect(api.calls(.get, "/api/artists").count == 2)
  }

  @Test func aListKeptAnswersWhenTheServerDoesnt() async throws {
    let api = FakeAPI.demoLibrary()
    let session = demoSession(api: api)
    let car = CarLibrary(session: session)
    _ = try await car.artists()
    session.queries.invalidate("artists")
    api.fail(.get, "/api/artists", with: APIError.offline)
    #expect(try await car.artists() == Demo.artists)
  }

  @Test func aListNeverAnsweredFails() async {
    let car = CarLibrary(session: demoSession(api: OfflineAPI()))
    await #expect(throws: APIError.self) { try await car.artists() }
  }

  @Test func anArtistsPage() async throws {
    let api = FakeAPI.demoLibrary()
    let car = CarLibrary(session: demoSession(api: api))
    let detail = try await car.artist(Demo.artist.id)
    #expect(detail.id == Demo.artist.id)
    _ = try await car.artist(Demo.artist.id)
    #expect(api.calls(.get, "/api/artists/\(Demo.artist.id)").count == 1)
  }

  @Test func thePlaylists() async {
    let car = CarLibrary(session: demoSession())
    #expect(await car.playlists() == [Demo.playlist])
  }
}

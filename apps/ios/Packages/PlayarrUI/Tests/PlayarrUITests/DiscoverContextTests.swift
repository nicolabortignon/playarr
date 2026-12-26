import PlayarrAPI
import Testing
@testable import PlayarrUI

@MainActor @Suite struct DiscoverContextTests {
  let log = EventLog()

  private func context(_ api: FakeAPI, forward: @escaping @MainActor ([CacheFamily]) -> Void = { _ in }) -> DiscoverContext {
    DiscoverContext(api: api, account: account(), clock: TestClock(), toast: log.toast, forward: forward)
  }

  @Test func followsTheServersHealthAndTheAccount() async {
    let api = FakeAPI()
    api.on(.get, "/api/health", health(requests: false))
    let context = context(api)
    #expect(context.gate.allowsRequests)  // health not known yet
    await context.refreshHealth()
    #expect(!context.gate.allowsRequests)
    #expect(context.gate.hasManager)
    context.update(account(canRequest: false))
    #expect(!context.gate.canRequest)
  }

  @Test func saysWhenHealthCouldntBeKnown() async {
    let api = FakeAPI()
    api.fail(.get, "/api/health", status: 502, "Bad gateway")
    let context = context(api)
    await context.refreshHealth()
    #expect(context.healthFailed)
    #expect(context.gate.hasManager)  // assumed, as before it answered
    // Known once: a later failure keeps what was known.
    api.on(.get, "/api/health", health(manager: false, requests: false))
    await context.refreshHealth()
    #expect(!context.healthFailed)
    api.fail(.get, "/api/health", status: 502, "Bad gateway")
    await context.refreshHealth()
    #expect(!context.healthFailed)
    #expect(!context.gate.hasManager)
  }

  @Test func asksForTheLibraryAgainOnceHealthSaysItChanged() async {
    let api = FakeAPI()
    var forwarded: [CacheFamily] = []
    let context = context(api) { forwarded += $0 }
    func libraryHealth(albums: Int, tracks: Int, refreshedAt: String) -> HealthStatus {
      var status = health()
      status.library = LibraryStats(artists: 10, albums: albums, tracks: tracks, durationSeconds: 3600, sizeBytes: tracks * 1000, refreshedAt: refreshedAt)
      return status
    }
    api.on(.get, "/api/health", libraryHealth(albums: 100, tracks: 1200, refreshedAt: "2026-11-07T10:00:00Z"))
    await context.refreshHealth()
    #expect(forwarded.isEmpty)
    // Synced again, nothing new.
    api.on(.get, "/api/health", libraryHealth(albums: 100, tracks: 1200, refreshedAt: "2026-11-07T10:15:00Z"))
    await context.refreshHealth()
    #expect(forwarded.isEmpty)
    // An album someone else asked for arrived.
    api.on(.get, "/api/health", libraryHealth(albums: 101, tracks: 1212, refreshedAt: "2026-11-07T10:30:00Z"))
    await context.refreshHealth()
    #expect(forwarded == CacheFamily.landed)
    #expect(context.generation(.albums) == 1)
  }

  @Test func marksAnswersStaleHereAndInTheApp() {
    var forwarded: [CacheFamily] = []
    let context = context(FakeAPI()) { forwarded += $0 }
    context.invalidate([.discover, .albums, .discover])
    #expect(context.generation(.discover) == 1)
    #expect(context.generation(.albums) == 1)
    #expect(context.generation(.search) == 0)
    #expect(forwarded == [.discover, .albums, .discover])
  }

  @Test func keepsADiscographyAMinuteUnlessItGoesStale() async throws {
    let api = FakeAPI()
    api.on(.get, "/api/discover/artists/a-1", DiscoverArtistDetail(mbid: "a-1", name: "Air", genres: [], albums: []))
    let context = context(api)
    _ = try await context.discoverArtist("a-1")
    _ = try await context.discoverArtist("a-1")
    #expect(api.calls.count == 1)
    context.invalidate([.discoverArtist])
    _ = try await context.discoverArtist("a-1")
    #expect(api.calls.count == 2)
  }

  @Test func aRequestThatLandsRefreshesDiscover() async {
    let api = FakeAPI()
    api.on(.get, "/api/requests", [albumRequest("rg-1", "Mezzanine", .importing)])
    api.then(.get, "/api/requests", [albumRequest("rg-1", "Mezzanine", .available, albumId: 70)])
    let context = context(api)
    await context.requests.refresh()
    await context.requests.refresh()
    #expect(context.generation(.discover) == 1)
    #expect(context.generation(.discoverArtist) == 1)
    #expect(log.toasts == ["“Mezzanine” is ready to play"])
  }

  @Test func asksForHealthEveryMinuteAndTheRequestsUntilStopped() async {
    let api = FakeAPI()
    api.on(.get, "/api/health", health())
    api.on(.get, "/api/requests", [AlbumRequest]())
    let clock = TestClock()
    let context = DiscoverContext(api: api, account: account(), clock: clock, toast: log.toast)
    context.start()
    await eventually { clock.sleeping == 2 }
    #expect(clock.pendingSleep == .seconds(60))
    clock.advance(by: .seconds(60))
    await eventually { clock.sleeping == 2 && api.calls(.get, "/api/health").count == 2 }
    #expect(api.calls(.get, "/api/requests").count == 2)
    context.stop()
    clock.advance(by: .seconds(60))
    try? await Task.sleep(for: .milliseconds(20))
    #expect(api.calls(.get, "/api/health").count == 2)
    #expect(context.health == health())
  }
}

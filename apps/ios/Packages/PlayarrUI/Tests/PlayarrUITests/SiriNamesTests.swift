import Foundation
import PlayarrAPI
import PlayarrPlayer
import Testing
@testable import PlayarrUI

@MainActor @Suite struct SiriNamesTests {
  /// The names Siri was given, in order.
  final class Given {
    var names: [[String]] = []
  }

  @Test func playlistsThenMixesOnceEach() {
    var other = Demo.playlist
    other.id = 99
    other.name = Demo.mix.title
    #expect(SiriNames.names(playlists: [Demo.playlist, other], mixes: [Demo.mix]) == [Demo.playlist.name, Demo.mix.title])
  }

  @Test func setsTheActiveAccountsAndClearsOnSignOut() async {
    let given = Given()
    let names = SiriNames { given.names.append($0) }
    await names.update(session: demoSession())
    #expect(given.names.last?.contains(Demo.playlist.name) == true)
    #expect(given.names.last?.contains(Demo.mix.title) == true)
    await names.update(session: nil)
    #expect(given.names.last == [])
  }

  @Test func aSlowAnswerDoesntPutBackTheNamesOfAnAccountSignedOut() async {
    let given = Given()
    let names = SiriNames { given.names.append($0) }
    let api = FakeAPI.demoLibrary()
    let gate = Gate()
    api.hold(.get, "/api/playlists", until: gate)
    let session = demoSession(api: api)

    let slow = Task { await names.update(session: session) }
    while api.calls(.get, "/api/playlists").isEmpty { await Task.yield() }
    await names.update(session: nil)
    await gate.open()
    await slow.value

    #expect(given.names == [[]])
  }

  func app(_ given: Given, told: Gate) -> AppModel {
    let directory = FileManager.default.temporaryDirectory.appending(path: "playarr-\(UUID().uuidString)", directoryHint: .isDirectory)
    let app = AppModel(
      store: ServerStore(directory: directory, secrets: InMemorySecretStore()), browser: ServerBrowser(), appVersion: AppVersion("1.0.0"),
      device: DeviceInfo(name: "Test", platform: "ios"), playback: PlaybackSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!),
      makeSession: { record, model in try AccountSession.demo(record, model: model, api: FakeAPI.demoLibrary(), offline: true) })
    app.siriNames = SiriNames { names in
      given.names.append(names)
      Task { await told.open() }
    }
    return app
  }

  @Test func theAppTellsSiriOncePerAccountAndClearsTheNamesOnSigningOut() async throws {
    let given = Given()
    let told = Gate()
    let app = app(given, told: told)
    try app.store.signedIn(SignInResponse(token: "a", account: Demo.account), server: Demo.server, at: Demo.baseURL)
    app.syncSession()
    await told.wait()
    #expect(given.names.count == 1)
    #expect(given.names.last?.contains(Demo.playlist.name) == true)

    // Asked again for the same account (as each App Intent does): the names aren't set again.
    app.syncSession()
    app.syncSession()

    await app.store.signOut(try #require(app.session?.key))
    app.syncSession()
    await told.wait()
    #expect(given.names == [given.names[0], []])
  }

  @Test func theDemoHasNone() {
    #expect(AppModel.demo().siriNames == nil)
  }
}

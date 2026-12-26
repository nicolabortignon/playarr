import Foundation
import PlayarrAPI
import Testing
@testable import PlayarrUI

@MainActor @Suite struct SourcesModelTests {
  let api = FakeAPI()
  let clock = TestClock()

  @Test func describesEachSourceLikeTheWeb() {
    #expect(SourceText.details(Samples.manager()) == "http://192.168.1.10:8686 · 1200 songs · 100 albums")
    #expect(SourceText.details(Samples.folder(access: .smb)) == "smb://guest@nas/music/Albums · 1 song · 1 album")
    #expect(SourceText.details(Samples.folder(access: .ssh)) == "guest@nas:/music · 1 song · 1 album")
    #expect(SourceText.status(Samples.folder(syncing: true)) == ("Syncing…", .accent))
    #expect(SourceText.status(Samples.folder(matching: 3)) == ("Matching… 3 albums left · about 10 s", .accent))
    #expect(SourceText.status(Samples.folder()) == ("Not synced yet", .muted))
    var broken = Samples.folder()
    broken.error = "Folder not found"
    #expect(SourceText.status(broken) == ("Folder not found", .error))
    #expect(
      SourceText.removeQuestion(Samples.manager())
        == LossQuestion(
          title: "Remove “Library manager”?",
          message:
            "Its 1200 songs leave your library; playlists and Favorites keep them in their place, grayed out. The files themselves aren’t touched, and adding the source again brings them back.",
          verb: "Remove"))
    #expect(SourceText.removeQuestion(Samples.folder()).message.hasPrefix("Its song leaves your library;"))
  }

  @Test func summarisesAlbumsAndMatchesLikeTheWeb() throws {
    let manager = try #require(SourceText.albumSummary(Samples.manager()))
    #expect(manager.map(\.label) == ["complete albums", "incomplete albums", "unidentified"])
    #expect(manager.map(\.count) == [80, 15, 5])
    #expect(SourceText.albumSummary(Samples.folder())?.map(\.label) == ["on complete albums", "on incomplete albums", "unidentified"])
    #expect(SourceText.matchSummary(Samples.manager()) == nil)
    #expect(SourceText.matchSummary(Samples.folder()) == nil)
    let folder = try #require(SourceText.matchSummary(Samples.folder(review: 3, matched: 1, ignored: 2)))
    #expect(folder.matched == "1 song matched")
    #expect(folder.notMatched == "3 not matched")
    #expect(folder.leftAsTagged == "2 left as tagged")
  }

  @Test func pollsQuicklyWhileASourceSyncsAndRefreshesTheLibraryAfter() async {
    var libraryChanges = 0
    let model = SourcesModel(api: api, clock: clock) { libraryChanges += 1 }
    api.on(.get, "/api/settings/sources", Samples.sources([Samples.manager(syncing: true)]))
    api.then(.get, "/api/settings/sources", Samples.sources([Samples.manager()]))
    let polling = Task { await model.poll() }
    #expect(await clock.nextSleep() == .seconds(2))
    #expect(model.sources.first?.syncing == true)
    clock.advance(by: .seconds(2))
    #expect(await clock.nextSleep() == .seconds(30))
    #expect(libraryChanges == 1)
    #expect(api.calls(.get, "/api/settings/sources").count == 2)
    polling.cancel()
  }

  @Test func savesANewOrderOnlyWhenItChanged() async {
    let model = SourcesModel(api: api, clock: clock)
    api.on(.get, "/api/settings/sources", Samples.sources([Samples.manager(), Samples.folder()]))
    await model.load()
    api.on(.put, "/api/settings/sources/order", Samples.sources([Samples.folder(), Samples.manager()]))
    await model.move(fromOffsets: IndexSet(integer: 0), toOffset: 1)
    #expect(api.calls(.put, "/api/settings/sources/order").isEmpty)
    await model.move(fromOffsets: IndexSet(integer: 0), toOffset: 2)
    #expect(api.bodies(.put, "/api/settings/sources/order") == [#"{"ids":[2,1]}"#])
    #expect(model.sources.map(\.id) == [2, 1])
  }

  @Test func movesASourceOnePlaceFromItsMenu() async {
    let model = SourcesModel(api: api, clock: clock)
    api.on(.get, "/api/settings/sources", Samples.sources([Samples.manager(), Samples.folder(), Samples.folder(id: 3, name: "Vinyl rips")]))
    await model.load()
    api.on(.put, "/api/settings/sources/order", Samples.sources([Samples.folder(), Samples.manager(), Samples.folder(id: 3, name: "Vinyl rips")]))
    await model.move(Samples.folder(), by: -1)
    #expect(api.bodies(.put, "/api/settings/sources/order") == [#"{"ids":[2,1,3]}"#])
    api.on(.put, "/api/settings/sources/order", Samples.sources([Samples.folder(), Samples.folder(id: 3, name: "Vinyl rips"), Samples.manager()]))
    await model.move(Samples.manager(), by: 1)
    #expect(api.bodies(.put, "/api/settings/sources/order").last == #"{"ids":[2,3,1]}"#)
    // Nowhere further to go: nothing is sent.
    await model.move(Samples.manager(), by: 1)
    #expect(api.calls(.put, "/api/settings/sources/order").count == 2)
  }

  @Test func putsTheOrderBackWhenSavingItFails() async {
    let model = SourcesModel(api: api, clock: clock)
    api.on(.get, "/api/settings/sources", Samples.sources([Samples.manager(), Samples.folder()]))
    await model.load()
    api.fail(.put, "/api/settings/sources/order", "Unknown source")
    await model.move(fromOffsets: IndexSet(integer: 1), toOffset: 0)
    #expect(model.sources.map(\.id) == [1, 2])
    #expect(model.error == "Unknown source")
  }

  @Test func removesRescansAndMatchesAgain() async {
    var libraryChanges = 0
    let model = SourcesModel(api: api, clock: clock) { libraryChanges += 1 }
    let folder = Samples.folder()
    api.on(.get, "/api/settings/sources", Samples.sources([folder]))
    api.on(.post, "/api/settings/sources/2/rescan", json: "")
    api.on(.post, "/api/settings/sources/2/rematch", json: "")
    api.on(.delete, "/api/settings/sources/2", json: "")
    await model.rescan(folder)
    await model.rematch(folder)
    #expect(model.rematching.isEmpty)
    await model.remove(folder)
    #expect(api.calls.map(\.description).filter { !$0.hasPrefix("GET") } == [
      "POST /api/settings/sources/2/rescan", "POST /api/settings/sources/2/rematch", "DELETE /api/settings/sources/2",
    ])
    #expect(libraryChanges == 1)
  }

  @Test func showsTheServersMessageWhenAChangeFails() async {
    let model = SourcesModel(api: api, clock: clock)
    api.on(.get, "/api/settings/sources", Samples.sources([Samples.manager()], canEdit: false))
    api.fail(.post, "/api/settings/sources/1/rescan", status: 403, "Only an admin can change this")
    await model.rescan(Samples.manager())
    #expect(model.error == "Only an admin can change this")
    #expect(model.canEdit == false)
  }
}

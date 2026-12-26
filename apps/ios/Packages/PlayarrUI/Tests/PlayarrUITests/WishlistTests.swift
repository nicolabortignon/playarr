import PlayarrAPI
import Testing
@testable import PlayarrUI

@MainActor @Suite struct WishlistTests {
  let log = EventLog()
  let notifier = FakeNotifier()
  private let ref = AlbumRef(mbid: "rg-heligoland", artistName: "Massive Attack", albumTitle: "Heligoland")
  private let byName = AlbumRef(artistName: "massive attack", albumTitle: "Heligoland")

  @Test func savingDoesNotSearchAskForApprovalOrPromptForNotifications() async throws {
    let model = RequestsModel(api: DemoRequestsAPI(.wishlist), notifier: notifier, toast: log.toast, invalidate: log.invalidate)
    model.request(ref, wishlistOnly: true)
    await eventually { model.pendingState(for: ref) == nil }
    let saved = try #require(model.shown?.first)
    #expect(saved.wishlistOnly == true)
    #expect(saved.approval == nil)
    #expect(RequestRowText.state(saved) == "Saved")
    #expect(log.toasts == ["Saved “Heligoland” to your wishlist"])
    #expect(notifier.asked == 0)
    #expect(log.invalidated.isEmpty)
    #expect(model.activeCount == 0)
    #expect(model.newsCount == 0)
    #expect(model.buttonState(for: byName, availability: availability(.noneValue), allowed: true, wishlistOnly: true) == .saved)
    await model.refresh()
    await model.refresh()
    #expect(model.shown == [saved])
    model.hide(saved)
    #expect(model.shown == [])
    model.unhide(saved)
    #expect(model.shown == [saved])
    model.hide(saved)
    await model.remove(saved)
    await model.refresh()
    #expect(model.shown == [])
    #expect(model.buttonState(for: ref, availability: availability(.noneValue), allowed: true, wishlistOnly: true) == .request)
  }

  @Test func aSlowPollCannotPutADeletedAlbumBack() async {
    let api = FakeAPI()
    let hold = Gate()
    var saved = albumRequest("rg-heligoland", "Heligoland", .waiting, mine: true)
    saved.wishlistOnly = true
    api.on(.get, "/api/requests", [saved])
    api.on(.delete, "/api/wishlist/rg-heligoland", json: "")
    let model = RequestsModel(api: api, toast: log.toast, invalidate: log.invalidate)
    await model.refresh()
    api.hold(.get, "/api/requests", until: hold)
    let pending = Task { await model.refresh() }
    await eventually { api.calls(.get, "/api/requests").count == 2 }
    model.hide(saved)
    await model.remove(saved)
    await hold.open()
    await pending.value
    #expect(model.shown == [])
    #expect(model.removing.isEmpty)
  }

  @Test func savingByNameUsesTheReturnedIdForDeletionAndRecoversFromErrors() async {
    let api = FakeAPI()
    var saved = albumRequest("wish-123", "Heligoland", .waiting, mine: true)
    saved.wishlistOnly = true
    api.on(.post, "/api/wishlist", saved)
    api.fail(.get, "/api/requests", with: APIError.offline)
    let model = RequestsModel(api: api, notifier: notifier, toast: log.toast, invalidate: log.invalidate)
    model.request(byName, wishlistOnly: true)
    await eventually { model.pendingState(for: byName) == nil }
    #expect(model.shown == [saved])
    #expect(api.bodies(.post, "/api/wishlist") == [#"{"albumTitle":"Heligoland","artistName":"massive attack"}"#])
    #expect(model.buttonState(for: ref, availability: availability(.noneValue), allowed: true, wishlistOnly: true) == .saved)
    model.request(ref, wishlistOnly: true)
    #expect(model.pendingState(for: ref) == nil)
    await model.approve(saved)
    #expect(api.calls(.post, "/api/requests/wish-123/approve").isEmpty)
    api.fail(.delete, "/api/wishlist/wish-123", "Couldn’t remove album")
    model.hide(saved)
    await model.remove(saved)
    #expect(model.shown == [saved])
    #expect(log.errors == ["Couldn’t remove album"])
    api.on(.delete, "/api/wishlist/wish-123", json: "")
    model.hide(saved)
    await model.remove(saved)
    #expect(model.shown == [])
    #expect(model.removing.isEmpty)
    #expect(api.calls(.delete, "/api/wishlist/wish-123").count == 2)
    #expect(api.calls(.delete, "/api/requests/wish-123").isEmpty)
  }

  @Test func aPendingSaveNeverFallsBackToASearchAfterPermissionsChange() async {
    let api = FakeAPI()
    let hold = Gate()
    api.fail(.post, "/api/wishlist", status: 409, "Wishlist permissions changed")
    api.hold(.post, "/api/wishlist", until: hold)
    let context = DiscoverContext(api: api, account: account(requestAccess: .wishlist), toast: log.toast)
    let model = context.requests
    model.request(ref, wishlistOnly: context.gate.wishlistOnly)
    context.update(account(requestAccess: .on))
    #expect(model.pendingState(for: ref) == .requesting)
    await hold.open()
    await eventually { model.pendingState(for: ref) == nil }
    #expect(api.calls(.post, "/api/wishlist").count == 1)
    #expect(api.calls(.post, "/api/requests").isEmpty)
    #expect(log.errors == ["Wishlist permissions changed"])
    #expect(context.generation(.health) == 1)
    #expect(context.generation(.requests) == 1)
  }

  @Test func aLateSaveCannotReplaceAnAlbumOnANewlyManagedList() async {
    let api = FakeAPI()
    let hold = Gate()
    var saved = albumRequest("rg-heligoland", "Heligoland", .waiting, mine: true)
    saved.wishlistOnly = true
    let managed = albumRequest("rg-heligoland", "Heligoland", .searching, mine: true)
    api.on(.post, "/api/wishlist", saved)
    api.hold(.post, "/api/wishlist", until: hold)
    api.on(.get, "/api/requests", [managed])
    let model = RequestsModel(api: api, toast: log.toast, invalidate: log.invalidate)
    model.request(ref, wishlistOnly: true)
    await eventually { api.calls(.post, "/api/wishlist").count == 1 }
    await model.refresh()
    await hold.open()
    await eventually { model.pendingState(for: ref) == nil }
    #expect(model.shown == [managed])
  }

  @Test func aDelayedRemovalStaysInTheOriginalListAfterPermissionsChange() async {
    let api = FakeAPI()
    var saved = albumRequest("rg-heligoland", "Heligoland", .waiting, mine: true)
    saved.wishlistOnly = true
    let managed = albumRequest("rg-heligoland", "Heligoland", .searching, mine: true)
    api.on(.get, "/api/requests", [saved])
    api.then(.get, "/api/requests", [managed])
    api.fail(.delete, "/api/wishlist/rg-heligoland", status: 403, "Wishlist permissions changed")
    let model = RequestsModel(api: api, toast: log.toast, invalidate: log.invalidate)
    await model.refresh()
    model.hide(saved)
    await model.refresh()
    #expect(model.shown == [managed])
    model.unhide(saved)
    #expect(api.calls.filter { $0.method == .delete }.isEmpty)
    model.hide(saved)
    await model.remove(saved)
    #expect(api.calls(.delete, "/api/wishlist/rg-heligoland").count == 1)
    #expect(api.calls(.delete, "/api/requests/rg-heligoland").isEmpty)
    #expect(model.shown == [managed])
    #expect(model.removing.isEmpty)
    #expect(log.errors == ["Wishlist permissions changed"])
  }
}

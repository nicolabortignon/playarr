import Foundation
import PlayarrAPI
import Testing
@testable import PlayarrUI

@MainActor @Suite struct AccountsModelTests {
  let api = FakeAPI()
  static let nicola = Account(id: 1, username: "nicola", name: "Nicola", role: .admin, canRequest: true, sources: nil, hasPassword: true)
  static let sam = Account(id: 2, username: "sam", name: "Sam", role: .member, canRequest: false, sources: nil, hasPassword: true)
  static let creativeCommons = Samples.folder(id: 2, name: "Creative Commons")
  static let setup = SetupCode(code: "ABCD2345", link: "http://nas:4000/redeem?code=ABCD2345", expiresAt: "2026-11-10T10:00:00Z")
  static let phone = SessionInfo(id: 7, device: "iPhone", platform: "ios", createdAt: "2026-11-03T10:00:00Z", lastSeenAt: "2026-11-03T11:00:00Z", current: true)
  static let ipad = SessionInfo(id: 8, device: "Playarr on iPad", platform: "ipados", createdAt: "2026-11-02T10:00:00Z", lastSeenAt: "2026-11-02T11:00:00Z", current: false)

  /// An account as the admin list answers it, with its counts.
  static func listed(_ account: Account, plays: Int = 0, playlists: Int = 0) -> ListedAccount {
    ListedAccount(
      id: account.id, username: account.username, name: account.name, role: account.role, canRequest: account.canRequest,
      sources: account.sources, hasPassword: account.hasPassword, plays: plays, playlists: playlists)
  }

  func signedIn(as me: Account) {
    api.on(.get, "/api/auth/me", me)
    api.on(.get, "/api/accounts/\(me.id)/sessions", [Self.phone, Self.ipad])
    api.on(.get, "/api/accounts", [Self.listed(Self.nicola, plays: 1234, playlists: 3), Self.listed(Self.sam, plays: 1)])
    api.on(.get, "/api/settings/sources", Samples.sources([Samples.manager(), Self.creativeCommons]))
  }

  @Test func showsAMemberOnlyTheirOwnNameAndDevices() async {
    signedIn(as: Self.sam)
    let model = AccountsModel(api: api)
    await model.load()
    #expect(!model.isAdmin && model.accounts == nil)
    #expect(model.signedInText == "Signed in as sam.")
    #expect(model.sessions[2]?.map(\.device) == ["iPhone", "Playarr on iPad"])
    #expect(api.calls(.get, "/api/accounts").isEmpty)
    api.on(.delete, "/api/accounts/2/sessions/8", [Self.phone])
    await model.endSession(Self.ipad, of: 2)
    #expect(model.sessions[2]?.count == 1)
  }

  @Test func renamesYouAndTellsTheStore() async {
    signedIn(as: Self.sam)
    var stored: Account?
    let model = AccountsModel(api: api, accountChanged: { stored = $0 })
    await model.load()
    #expect(!model.canRename)
    model.name = " Samantha "
    var renamed = Self.sam
    renamed.name = "Samantha"
    api.on(.patch, "/api/accounts/2", renamed)
    await model.rename()
    #expect(api.bodies(.patch, "/api/accounts/2") == [#"{"name":"Samantha"}"#])
    #expect(stored?.name == "Samantha" && model.notice == "Name saved")
  }

  @Test func addsAnAccountAndShowsItsSetupCode() async {
    signedIn(as: Self.nicola)
    let model = AccountsModel(api: api)
    await model.load()
    let form = AccountFormModel(account: nil, sources: model.sources)
    #expect(form.requestAccess == .on && form.everySource && form.role == .member)
    form.name = "App Review"
    form.username = "Reviewer!"
    #expect(form.usernameProblem == AccountFormModel.usernameRule && !form.canSubmit)
    form.username = " Reviewer "
    form.requestAccess = .off
    form.everySource = false
    form.toggle(Self.creativeCommons)
    let reviewer = Account(id: 3, username: "reviewer", name: "App Review", role: .member, canRequest: false, sources: [2], hasPassword: false)
    api.on(.post, "/api/accounts", CreatedAccount(account: reviewer, setup: Self.setup))
    #expect(await model.create(form))
    #expect(
      api.bodies(.post, "/api/accounts") == [
        #"{"canRequest":false,"locked":[],"name":"App Review","requestAccess":"off","role":"member","sources":[2],"username":"reviewer"}"#
      ])
    #expect(model.setupShown?.setup.code == "ABCD2345")
    #expect(model.accounts?.map(\.id) == [1, 2, 3])
    // Whether it's set up is a line of its own ("Invited · not set up yet"), not part of the summary.
    #expect(model.summary(reviewer) == "reviewer · member · Creative Commons")
    #expect(model.activityText(reviewer) == nil)
    #expect(AccountsModel.setupText(Self.setup).hasPrefix("Give them this code or link: they choose their own password with it. It works once, until "))
  }

  @Test func showsTheServersMessageWhenAUsernameIsTaken() async {
    signedIn(as: Self.nicola)
    let model = AccountsModel(api: api)
    await model.load()
    let form = AccountFormModel(account: nil, sources: [])
    form.name = "Sam"
    form.username = "sam"
    api.fail(.post, "/api/accounts", "That username is taken")
    #expect(await model.create(form) == false)
    #expect(model.error == "That username is taken" && model.setupShown == nil)
  }

  @Test func sendsOnlyWhatChangedWhenEditing() async {
    signedIn(as: Self.nicola)
    let model = AccountsModel(api: api)
    await model.load()
    let form = AccountFormModel(account: Self.sam, sources: model.sources)
    #expect(form.patch == nil)
    #expect(await model.update(form))
    #expect(api.calls(.patch, "/api/accounts/2").isEmpty)
    form.requestAccess = .on
    form.everySource = false
    form.toggle(Self.creativeCommons)
    var changed = Self.sam
    changed.canRequest = true
    changed.requestAccess = .on
    changed.sources = [2]
    api.on(.patch, "/api/accounts/2", changed)
    #expect(await model.update(form))
    #expect(api.bodies(.patch, "/api/accounts/2") == [#"{"canRequest":true,"requestAccess":"on","sources":[2]}"#])
    #expect(model.accounts?.last?.sources == [2])
  }

  @Test func makesAMemberAskAnAdminFirst() async {
    var sam = Self.sam
    sam.canRequest = true
    sam.requestAccess = .on
    let form = AccountFormModel(account: sam, sources: [])
    #expect(form.requestChoices.map(\.access) == [.on, .ask, .wishlist, .off])
    form.requestAccess = .ask
    // It may still ask, which servers older than requestAccess go by: only how changes.
    #expect(form.patch == AccountPatch(requestAccess: .ask))
    var asking = sam
    asking.requestAccess = .ask
    #expect(AccountFormModel(account: asking, sources: []).requestAccess == .ask)
    #expect(AccountsModel(api: api).summary(asking) == "sam · member · searches need approval · every source")
    form.requestAccess = .off
    #expect(form.patch == AccountPatch(canRequest: false, requestAccess: .off))
  }

  @Test func onlyAMemberAsksFirst() async {
    let form = AccountFormModel(account: nil, sources: [])
    form.name = "Jo"
    form.username = "jo"
    form.requestAccess = .ask
    form.role = .admin
    #expect(form.requestChoices.map(\.access) == [.on, .wishlist, .off])
    #expect(form.chosenAccess == .on)
    let model = AccountsModel(api: api)
    let jo = Account(id: 3, username: "jo", name: "Jo", role: .admin, canRequest: true, requestAccess: .on, sources: nil, hasPassword: false)
    api.on(.post, "/api/accounts", CreatedAccount(account: jo, setup: Self.setup))
    #expect(await model.create(form))
    #expect(api.bodies(.post, "/api/accounts") == [#"{"canRequest":true,"locked":[],"name":"Jo","requestAccess":"on","role":"admin","sources":null,"username":"jo"}"#])
    // A member made an admin doesn't keep asking first.
    var asking = Self.sam
    asking.canRequest = true
    asking.requestAccess = .ask
    let promoted = AccountFormModel(account: asking, sources: [])
    promoted.role = .admin
    #expect(promoted.patch == AccountPatch(role: .admin, requestAccess: .on))
  }

  @Test func saveOnlyIsIndependentOfApprovalAndRole() {
    let form = AccountFormModel(account: Self.sam, sources: [])
    form.requestAccess = .wishlist
    #expect(form.patch == AccountPatch(canRequest: true, requestAccess: .wishlist))
    form.role = .admin
    #expect(form.chosenAccess == .wishlist)
    var stored = Self.sam
    stored.canRequest = true
    stored.requestAccess = .wishlist
    #expect(AccountFormModel(account: stored, sources: []).patch == nil)
    #expect(AccountsModel(api: api).summary(stored) == "sam · member · wishlist only · every source")
  }

  @Test func readsAServerThatPredatesAskingFirst() {
    // Only canRequest: on or off.
    #expect(AccountFormModel(account: Self.nicola, sources: []).requestAccess == .on)
    #expect(AccountFormModel(account: Self.sam, sources: []).requestAccess == .off)
    #expect(AccountsModel(api: api).summary(Self.nicola) == "nicola · admin · automatic searches · every source")
  }

  @Test func locksWhatAMemberMayChangeOnTheirDevices() {
    let form = AccountFormModel(account: Self.sam, sources: [])
    #expect(form.mayChange(.playback) && form.mayChange(.appearance))
    form.setMayChange(.appearance, false)
    form.setMayChange(.playback, false)
    // Sent in the form's order, and only once changed.
    #expect(form.patch == AccountPatch(locked: [.playback, .appearance]))
    form.setMayChange(.playback, true)
    #expect(form.patch == AccountPatch(locked: [.appearance]))
    var locked = Self.sam
    locked.locked = [.appearance]
    #expect(AccountFormModel(account: locked, sources: []).patch == nil)
    let model = AccountsModel(api: api)
    #expect(model.summary(locked) == "sam · member · every source · Appearance locked")
  }

  @Test func givesEverySourceBackWithNull() {
    var restricted = Self.sam
    restricted.sources = [2]
    let form = AccountFormModel(account: restricted, sources: [])
    form.everySource = true
    #expect(form.patch == AccountPatch(sources: .some(nil)))
  }

  @Test func resetsAnAccountWithANewCode() async {
    signedIn(as: Self.nicola)
    let model = AccountsModel(api: api)
    await model.load()
    api.on(.post, "/api/accounts/2/reset", Self.setup)
    let shown = await model.reset(Self.sam)
    #expect(shown?.account.hasPassword == false && shown?.setup == Self.setup)
    #expect(model.accounts?[1].hasPassword == false)
    #expect(model.summary(model.accounts![1]) == "sam · member · every source")
    #expect(model.sessions[2] == [])
  }

  /// This device's invites, on a day `setup` still works.
  static func invites() -> InviteStore { InviteStore(now: { InviteStoreTests.now }) }

  /// Jo, invited from another device (or long ago): this one has no link to copy.
  static let jo = Account(id: 3, username: "jo", name: "Jo", role: .member, canRequest: true, sources: nil, hasPassword: false)

  @Test func copiesTheInviteLinkThisDeviceMade() async {
    signedIn(as: Self.nicola)
    var copied: [String] = []
    var toasts: [String] = []
    let model = AccountsModel(api: api, invites: Self.invites(), copy: { copied.append($0) }, toast: { toasts.append($0) })
    await model.load()
    let form = AccountFormModel(account: nil, sources: model.sources)
    form.name = "Jo"
    form.username = "jo"
    api.on(.post, "/api/accounts", CreatedAccount(account: Self.jo, setup: Self.setup))
    #expect(await model.create(form))
    #expect(model.copyInvite(Self.jo))
    #expect(copied == ["http://nas:4000/redeem?code=ABCD2345"])
    #expect(toasts == ["Copied Jo’s invite link"])
  }

  @Test func withoutALinkOnThisDeviceCopyingAsksForANewOne() async {
    signedIn(as: Self.nicola)
    api.on(.get, "/api/accounts", [Self.listed(Self.nicola), Self.listed(Self.jo)])
    var copied: [String] = []
    let model = AccountsModel(api: api, invites: Self.invites(), copy: { copied.append($0) })
    await model.load()
    #expect(!model.copyInvite(Self.jo))
    #expect(copied.isEmpty)
    #expect(
      model.inviteQuestion(Self.jo)
        == LossQuestion(
          title: "New invite link for Jo?",
          message:
            "Playarr keeps no copy of an invite once it’s made, and this device has none for Jo: copying a link means making a new one, and the link or code Jo has now stops working.",
          verb: "Make a new link"))
    // Making the new link shows it, and from then on this device has it to copy.
    api.on(.post, "/api/accounts/3/reset", Self.setup)
    let shown = await model.reset(Self.jo)
    #expect(shown?.setup.link == "http://nas:4000/redeem?code=ABCD2345")
    #expect(model.copyInvite(Self.jo))
    #expect(copied == ["http://nas:4000/redeem?code=ABCD2345"])
  }

  @Test func forgetsAnInviteOnceItsAccountIsSetUpOrRemoved() async {
    signedIn(as: Self.nicola)
    api.on(.get, "/api/accounts", [Self.listed(Self.nicola), Self.listed(Self.jo), Self.listed(Self.sam)])
    let invites = Self.invites()
    invites.remember(Self.setup, for: Self.jo.id)
    invites.remember(Self.setup, for: Self.sam.id)
    let model = AccountsModel(api: api, invites: invites)
    await model.load()
    // Sam has set up since: their old link is no use.
    #expect(invites.invite(for: Self.sam.id) == nil)
    #expect(invites.invite(for: Self.jo.id) == Self.setup)
    api.on(.delete, "/api/accounts/3", [Self.listed(Self.nicola), Self.listed(Self.sam)])
    await model.remove(Self.jo)
    #expect(invites.invite(for: Self.jo.id) == nil)
  }

  @Test func neverOffersToRemoveTheLastAdmin() async {
    signedIn(as: Self.nicola)
    let model = AccountsModel(api: api)
    await model.load()
    #expect(!model.canRemove(Self.nicola) && model.canRemove(Self.sam))
    #expect(model.activityText(Self.nicola) == "1,234 songs played · 3 playlists")
    #expect(model.activityText(Self.sam) == "1 song played · 0 playlists")
    api.on(.delete, "/api/accounts/2", [Self.listed(Self.nicola)])
    await model.remove(Self.sam)
    #expect(model.accounts == [Self.nicola])
  }

  @Test func asksBeforeLosingSomethingForGoodNamingWhatGoes() async {
    // As AccountsPanel.tsx's dialogs: the question names what goes, the words what goes and what stays, then the verb.
    signedIn(as: Self.nicola)
    let model = AccountsModel(api: api)
    await model.load()
    #expect(
      model.removeQuestion(Self.sam)
        == LossQuestion(
          title: "Remove Sam?",
          message: "Their listening history (1 song played), mixes, Favorites and playlists are deleted for good, and every device they’re signed in on is signed out.",
          verb: "Remove"))
    #expect(
      model.removeQuestion(Self.nicola).message
        == "Your listening history (1,234 songs played), mixes, Favorites and 3 playlists are deleted for good, and every device you’re signed in on is signed out.")
    #expect(
      model.resetQuestion(Self.sam)
        == LossQuestion(
          title: "New setup code for Sam?",
          message: "Sam’s password stops working, and every device they’re signed in on is signed out, until a new password is chosen with the new code.",
          verb: "Make a new code"))
    #expect(
      model.resetQuestion(Self.nicola).message
        == "Your password stops working, and every device you’re signed in on is signed out, until a new password is chosen with the new code.")
    var invited = Self.sam
    invited.hasPassword = false
    #expect(model.resetQuestion(invited).message == "The code Sam was given before stops working.")
    #expect(
      AccountsModel.signOutQuestion(Self.ipad)
        == LossQuestion(
          title: "Sign out Playarr on iPad?", message: "It stops listening at once, and needs the password to sign in again.", verb: "Sign out"))
  }

  @Test func deletesOnlyTheSignedInAccountWithItsPasswordAndCleansUpAfterSuccess() async {
    signedIn(as: Self.sam)
    let path = "/api/accounts/me/delete"
    var deleted = false
    var signedOut = false
    let model = AccountsModel(api: api, signOutHere: { signedOut = true }, accountDeleted: { deleted = true })
    await model.load()
    #expect(model.hasServerAccount && !model.needsAnotherAdmin)
    #expect(await model.deleteMyAccount(password: "") == false)
    #expect(api.calls(.post, path).isEmpty)
    api.fail(.post, path, status: 403, "That password is incorrect")
    #expect(await model.deleteMyAccount(password: "wrong") == false)
    #expect(!signedOut && !deleted && model.error == "That password is incorrect")
    api.on(.post, path, json: "")
    #expect(await model.deleteMyAccount(password: " test password "))
    #expect(api.bodies(.post, path).last == #"{"password":" test password "}"#)
    #expect(deleted && !signedOut)
  }

  @Test func needsAnotherAdminWithAPasswordAndNeverUsesTheAdminRemoveRouteOnYourself() async {
    signedIn(as: Self.nicola)
    var other = Self.sam
    other.role = .admin
    other.hasPassword = false
    api.on(.get, "/api/accounts", [Self.listed(Self.nicola), Self.listed(other)])
    let model = AccountsModel(api: api, accountDeleted: {})
    await model.load()
    #expect(model.needsAnotherAdmin)
    #expect(await model.deleteMyAccount(password: "password") == false)
    #expect(api.calls(.post, "/api/accounts/me/delete").isEmpty)
    other.hasPassword = true
    api.on(.get, "/api/accounts", [Self.listed(Self.nicola), Self.listed(other)])
    await model.load()
    #expect(!model.needsAnotherAdmin && !model.canRemove(Self.nicola))
    await model.remove(Self.nicola)
    #expect(api.calls(.delete, "/api/accounts/1").isEmpty)
    api.fail(.post, "/api/accounts/me/delete", status: 404, "Not found")
    #expect(await model.deleteMyAccount(password: "password") == false)
    #expect(model.error?.contains("Settings → Updates") == true)
  }
}

import Foundation
import Observation
import PlayarrAPI

/// Settings → Accounts. Everyone renames themselves, sees the devices they're signed in on, signs any of
/// them out, and signs out here. Admins also list, add (a setup code to hand over), change, reset and
/// remove accounts, and sign out anyone's devices (AccountsPanel.tsx). Someone invited who never set up is
/// "Invited · not set up yet", with Copy invite link (the link this device made, while it works) and New code.
@MainActor @Observable
public final class AccountsModel {
  /// A new or reset account's one-time code, on screen until dismissed.
  public struct SetupShown: Identifiable, Equatable {
    public let account: Account
    public let setup: SetupCode
    public var id: String { setup.code }
  }

  public private(set) var me: Account?
  /// Every account (admins only).
  public private(set) var accounts: [Account]?
  /// How many songs each account has played and playlists it has made, by account id (admins only).
  public private(set) var activity: [Int: ListedAccount] = [:]
  /// For the library picker and the accounts' summaries (admins only).
  public private(set) var sources: [SourceInfo] = []
  public private(set) var sessions: [Int: [SessionInfo]] = [:]
  public private(set) var loadError: String?
  public private(set) var busy = false
  public var error: String?
  public private(set) var notice: String?
  public var setupShown: SetupShown?
  /// "Your name".
  public var name = ""

  @ObservationIgnored private let api: any APISending
  @ObservationIgnored private let signOutHere: @MainActor () async -> Void
  @ObservationIgnored private let accountDeleted: (@MainActor () async -> Void)?
  @ObservationIgnored private let accountChanged: @MainActor (Account) -> Void
  @ObservationIgnored private let invites: InviteStore
  @ObservationIgnored private let copy: @MainActor (String) -> Void
  @ObservationIgnored private let toast: @MainActor (String) -> Void

  /// The line under an account invited but never set up.
  public static let invitedLine = "Invited · not set up yet"

  public static let everyoneIntro =
    "Each account has its own history, mixes, Favorites and playlists, and hears every source or only the ones you pick. Admins change settings, sources and accounts. You never choose anyone’s password: a new or reset account gets a setup code."

  /// `signOutHere` ends this device's session (ServerStore.signOut); `accountChanged` keeps the store's copy of
  /// the signed-in account current (ServerStore.update). `invites` keeps the setup links made here; `copy` puts text on
  /// the clipboard; `toast` says what happened.
  public init(
    api: any APISending, signOutHere: @escaping @MainActor () async -> Void = {}, accountDeleted: (@MainActor () async -> Void)? = nil,
    accountChanged: @escaping @MainActor (Account) -> Void = { _ in },
    invites: InviteStore = InviteStore(), copy: @escaping @MainActor (String) -> Void = { _ in },
    toast: @escaping @MainActor (String) -> Void = { _ in }
  ) {
    self.api = api
    self.signOutHere = signOutHere
    self.accountDeleted = accountDeleted
    self.accountChanged = accountChanged
    self.invites = invites
    self.copy = copy
    self.toast = toast
  }

  public var isAdmin: Bool { me?.role == .admin }

  public func load() async {
    do {
      let me = try await api.send(API.Auth.me())
      self.me = me
      name = me.name
      loadError = nil
      await loadSessions(of: me.id)
      if me.role == .admin {
        listed(try await api.send(API.Accounts.list()))
        sources = (try? await api.send(API.Settings.sources()))?.sources ?? []
      }
    } catch {
      loadError = failureText(error)
    }
  }

  public func loadSessions(of accountId: Int) async {
    if let list = try? await api.send(API.Accounts.sessions(accountId: accountId)) { sessions[accountId] = list }
  }

  /// "Signed in as sam, an admin."
  public var signedInText: String {
    guard let me else { return "" }
    return "Signed in as \(me.username)\(me.role == .admin ? ", an admin" : "")."
  }

  public var canRename: Bool { !busy && !name.trimmed.isEmpty && name.trimmed.count <= 40 && name.trimmed != me?.name }

  public func rename() async {
    guard canRename, let me else { return }
    await act {
      let renamed = try await api.send(API.Accounts.update(id: me.id, AccountPatch(name: name.trimmed)))
      self.me = renamed
      replace(renamed)
      accountChanged(renamed)
      notice = "Name saved"
    }
  }

  /// Signs out one device of an account (not this one: that's "Sign out on this device").
  public func endSession(_ session: SessionInfo, of accountId: Int) async {
    await act { sessions[accountId] = try await api.send(API.Accounts.endSession(accountId: accountId, sessionId: session.id)) }
  }

  /// "Sign out on this device".
  public func signOut() async {
    await signOutHere()
  }

  /// Adds the account and shows its setup code; true once added.
  public func create(_ form: AccountFormModel) async -> Bool {
    guard form.canSubmit else { return false }
    return await act {
      let created = try await api.send(form.createEndpoint)
      accounts = (accounts ?? []) + [created.account]
      invites.remember(created.setup, for: created.account.id)
      setupShown = SetupShown(account: created.account, setup: created.setup)
    }
  }

  /// Saves what changed in the form; true once saved (or when nothing changed).
  public func update(_ form: AccountFormModel) async -> Bool {
    guard form.canSubmit, let account = form.account else { return false }
    guard let patch = form.patch else { return true }
    return await act {
      let changed = try await api.send(API.Accounts.update(id: account.id, patch))
      replace(changed)
      if changed.id == me?.id {
        me = changed
        accountChanged(changed)
      }
    }
  }

  /// After the question: a new setup code, to show; the account is signed out everywhere, and the code given before
  /// stops working.
  @discardableResult
  public func reset(_ account: Account) async -> SetupShown? {
    var shown: SetupShown?
    await act {
      let setup = try await api.send(API.Accounts.reset(id: account.id))
      sessions[account.id] = []
      var reset = account
      reset.hasPassword = false
      replace(reset)
      invites.remember(setup, for: account.id)
      shown = SetupShown(account: reset, setup: setup)
    }
    return shown
  }

  /// Copy invite link: the link this device made goes on the clipboard (true). Without one (made elsewhere, or
  /// expired) nothing is copied (false): the view asks whether to make a new one (`inviteQuestion`).
  @discardableResult
  public func copyInvite(_ account: Account) -> Bool {
    guard let invite = invites.invite(for: account.id) else { return false }
    copy(invite.link)
    toast("Copied \(account.name)’s invite link")
    return true
  }

  /// A new invite link, where this device had none to copy: the one given before stops working.
  func inviteQuestion(_ account: Account) -> LossQuestion {
    LossQuestion(
      title: "New invite link for \(account.name)?",
      message:
        "Playarr keeps no copy of an invite once it’s made, and this device has none for \(account.name): copying a link means making a new one, and the link or code \(account.name) has now stops working.",
      verb: "Make a new link")
  }

  /// A demo has no server account to delete.
  var hasServerAccount: Bool { accountDeleted != nil }

  /// An invitation alone leaves nobody able to manage the server.
  var needsAnotherAdmin: Bool {
    guard let me, me.role == .admin, let accounts else { return false }
    return !accounts.contains { $0.id != me.id && $0.role == .admin && $0.hasPassword }
  }

  func deleteMyAccount(password: String) async -> Bool {
    guard let me, let accountDeleted, !busy, !password.isEmpty, !needsAnotherAdmin else { return false }
    return await act {
      do {
        _ = try await api.send(API.Accounts.deleteMine(password: password))
      } catch APIError.server(404, _) {
        throw APIError.server(status: 404, message: "Ask an admin to update this server in Settings → Updates, then try again.")
      }
      invites.forget(me.id)
      await accountDeleted()
    }
  }

  /// The signed-in account uses its own password-confirmed action.
  public func canRemove(_ account: Account) -> Bool {
    account.id != me?.id && (account.role != .admin || (accounts ?? []).filter { $0.role == .admin }.count > 1)
  }

  /// After the question, for another account only.
  public func remove(_ account: Account) async {
    guard canRemove(account) else { return }
    let removed = await act { listed(try await api.send(API.Accounts.delete(id: account.id))) }
    if removed { invites.forget(account.id) }
  }

  /// Signing a device out: it can sign in again, but only with the password (AccountsPanel.tsx).
  static func signOutQuestion(_ session: SessionInfo) -> LossQuestion {
    LossQuestion(
      title: "Sign out \(session.device)?", message: "It stops listening at once, and needs the password to sign in again.",
      verb: "Sign out")
  }

  /// A new setup code: the password (or the code given before) stops working.
  func resetQuestion(_ account: Account) -> LossQuestion {
    let yours = account.id == me?.id
    let message =
      account.hasPassword
      ? "\(yours ? "Your" : "\(account.name)’s") password stops working, and every device \(yours ? "you’re" : "they’re") signed in on is signed out, until a new password is chosen with the new code."
      : "The code \(account.name) was given before stops working."
    return LossQuestion(title: "New setup code for \(account.name)?", message: message, verb: "Make a new code")
  }

  /// Removing an account: what goes with it, counted where the list said ("Their listening history (1,234 songs
  /// played), mixes, Favorites and 3 playlists are deleted for good…").
  func removeQuestion(_ account: Account) -> LossQuestion {
    let yours = account.id == me?.id
    let counts = activity[account.id]
    let history = counts.map { $0.plays > 0 ? "listening history (\(AdminText.count($0.plays)) \($0.plays == 1 ? "song" : "songs") played)" : nil }
      ?? nil
    let playlists = counts.map { $0.playlists > 0 ? AdminText.plural($0.playlists, "playlist") : nil } ?? nil
    let message =
      "\(yours ? "Your" : "Their") \(history ?? "listening history"), mixes, Favorites and \(playlists ?? "playlists") are deleted for good, and every device \(yours ? "you’re" : "they’re") signed in on is signed out."
    return LossQuestion(title: "Remove \(account.name)?", message: message, verb: "Remove")
  }

  /// "sam · member · automatic searches · Creative Commons · Playback locked". Whether it's set up is its own line
  /// (`invitedLine`).
  public func summary(_ account: Account) -> String {
    let names = Dictionary(sources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    let library: String
    if let ids = account.sources {
      library = ids.isEmpty ? "no sources" : ids.map { names[$0] ?? "source \($0)" }.joined(separator: ", ")
    } else {
      library = "every source"
    }
    let locked = AccountFormModel.deviceSettings.filter { account.locked?.contains($0.setting) == true }.map(\.label)
    let requests: String? =
      switch AccountFormModel.access(account) {
      case .on: "automatic searches"
      case .ask: "searches need approval"
      case .wishlist: "wishlist only"
      default: nil
      }
    return [
      account.username, account.role.rawValue, requests, library,
      locked.isEmpty ? nil : "\(locked.joined(separator: " and ")) locked",
    ]
      .compactMap { $0 }
      .joined(separator: " · ")
  }

  /// "1,234 songs played · 3 playlists", once the list has come; nothing for someone who never set up.
  public func activityText(_ account: Account) -> String? {
    guard account.hasPassword, let counts = activity[account.id] else { return nil }
    return "\(AdminText.count(counts.plays)) \(counts.plays == 1 ? "song" : "songs") played · \(AdminText.plural(counts.playlists, "playlist"))"
  }

  /// "Give them this code or link: …. It works once, until 10 November."
  public static func setupText(_ setup: SetupCode) -> String {
    let until = AdminText.date(setup.expiresAt).map { $0.formatted(.dateTime.day().month(.wide)) } ?? setup.expiresAt
    return "Give them this code or link: they choose their own password with it. It works once, until \(until)."
  }

  private func listed(_ list: [ListedAccount]) {
    accounts = list.map(\.account)
    activity = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    // Someone who has set up since needs no invite any more.
    for account in list where account.hasPassword { invites.forget(account.id) }
  }

  private func replace(_ account: Account) {
    if let index = accounts?.firstIndex(where: { $0.id == account.id }) { accounts?[index] = account }
  }

  @discardableResult
  private func act(_ work: () async throws -> Void) async -> Bool {
    busy = true
    error = nil
    notice = nil
    defer { busy = false }
    do {
      try await work()
      return true
    } catch {
      self.error = failureText(error)
      return false
    }
  }
}

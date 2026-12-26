import Foundation
import Observation
import PlayarrAPI

/// The account's album requests, kept fresh: asked for every 10 s while any is on its way and every minute otherwise.
/// When one of the account's own becomes playable the library is refreshed and the listener told, once; when someone's
/// starts waiting for an admin's answer, the admin is told (lib/queries.ts: useRequests, useWatchRequests,
/// useRequestAlbum, useAnswerRequest). A member's list holds the requests they asked for, an admin's every request. One
/// per signed-in account, owned by `DiscoverContext`.
@MainActor @Observable
public final class RequestsModel {
  public private(set) var requests: [AlbumRequest]?
  public private(set) var error: String?
  /// Requests on their way to the server, by `AlbumRef.requestKey`.
  public private(set) var pending: [String: PendingRequest] = [:]
  /// Hidden until Undo expires. The deletion path distinguishes the same id in the personal and managed lists.
  public private(set) var removing: Set<String> = []
  /// An admin's answers on their way to the server, by MusicBrainz id: true for Approve, false for Decline.
  public private(set) var answering: [String: Bool] = [:]
  /// The requests that were news when Requests showed them (arrived, or declined, since the last look): marked as new
  /// for as long as the page stays open, though the server has been told they've been seen (useSeeRequests).
  public private(set) var fresh: Set<String> = []

  @ObservationIgnored private let api: any APISending
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private let toast: @MainActor (String, Bool) -> Void
  /// Where stale families are reported (the owner may set it after making the model).
  @ObservationIgnored var invalidate: @MainActor ([CacheFamily]) -> Void
  @ObservationIgnored private let notifier: (any RequestNotifier)?
  @ObservationIgnored private var watch = RequestWatch()
  /// A poll that began before an edit must never put a deleted item back or undo a successful save.
  @ObservationIgnored private var revision = 0
  @ObservationIgnored private var poller: Task<Void, Never>?
  /// Requests is on screen: what's news there is seen as it comes.
  @ObservationIgnored private var showing = false
  @ObservationIgnored private var marking = false

  public init(
    api: any APISending, clock: any Clock<Duration> = ContinuousClock(), notifier: (any RequestNotifier)? = nil,
    toast: @escaping @MainActor (String, Bool) -> Void, invalidate: @escaping @MainActor ([CacheFamily]) -> Void
  ) {
    self.api = api
    self.clock = clock
    self.notifier = notifier
    self.toast = toast
    self.invalidate = invalidate
  }

  /// "2 requests in progress".
  public var activeCount: Int { RequestPolling.activeCount(requests) }

  /// The badge on Requests: the account's own requests that arrived or were declined since it last looked, and for an
  /// admin those waiting for their answer (a member's list never holds another's) (requestNewsCount).
  public var newsCount: Int {
    requests?.filter { $0.unseen == true || ($0.approval == .waiting && $0.mine == false) }.count ?? 0
  }

  /// The list as Requests shows it: without those being taken off it.
  public var shown: [AlbumRequest]? {
    removing.isEmpty ? requests : requests?.filter { !removing.contains(removal(of: $0).path) }
  }

  /// Asks now, then every 10 s or 60 s until `stopPolling()`.
  public func startPolling() {
    poller?.cancel()
    poller = Task { [weak self, clock] in
      while !Task.isCancelled {
        guard let wait = await self?.refreshForNextPoll() else { return }
        do { try await clock.sleep(for: wait) } catch { return }
      }
    }
  }

  public func stopPolling() {
    poller?.cancel()
    poller = nil
  }

  private func refreshForNextPoll() async -> Duration {
    await refresh()
    return RequestPolling.interval(after: requests)
  }

  /// Asks for the requests now; announces what changed, and with Requests on screen, has its news seen.
  public func refresh() async {
    revision += 1
    let started = revision
    do {
      let fresh = try await api.send(API.Requests.list())
      guard started == revision else { return }
      requests = fresh
      error = nil
      announce(watch.changes(in: fresh))
      if showing { await markSeen() }
    } catch is CancellationError {
    } catch {
      guard started == revision else { return }
      self.error = error.localizedDescription
    }
  }

  /// The library has what landed, whoever asked; the listener hears only of their own, and an admin of what waits for them.
  private func announce(_ changes: RequestWatch.Changes) {
    if !changes.landed.isEmpty { invalidate(CacheFamily.landed) }
    let yours = changes.landedForYou
    if let message = RequestWatch.message(for: yours) {
      toast(message, false)
      notifier?.landed(yours)
    }
    if let message = RequestWatch.waitingMessage(for: changes.waiting) {
      toast(message, false)
      notifier?.waiting(changes.waiting)
    }
  }

  /// Requests came on screen: its news has now been seen, and so is what comes while it stays open.
  public func opened() async {
    showing = true
    if requests == nil { await refresh() } else { await markSeen() }
  }

  /// Requests went off screen: what comes waits for the next look, and nothing stays marked as new.
  public func closed() {
    showing = false
    fresh = []
  }

  /// Tells the server the account has seen its news, which leaves the badge at once; it stays marked as new on the page.
  private func markSeen() async {
    let unseen = (requests ?? []).filter { $0.unseen == true }.map(\.mbid)
    guard !unseen.isEmpty, !marking else { return }
    marking = true
    defer { marking = false }
    fresh.formUnion(unseen)
    do {
      _ = try await api.send(API.Requests.seen(mbids: unseen))
      requests = requests?.map { request in
        var seen = request
        if unseen.contains(request.mbid) { seen.unseen = false }
        return seen
      }
    } catch {
      // Not said: the next look tries again. The badge stays meanwhile, which is all that's lost.
    }
  }

  public func pendingState(for album: AlbumRef) -> PendingRequest? { pending[album.requestKey] }

  public func buttonState(for album: AlbumRef, availability: Availability, allowed: Bool, wishlistOnly: Bool = false) -> RequestButtonState {
    let listed = entry(for: album)
    return RequestButtonState.make(
      availability, allowed: allowed, pending: pendingState(for: album),
      awaitingApproval: listed?.approval == .waiting && listed?.mine != false,
      wishlistOnly: wishlistOnly, saved: listed?.wishlistOnly == true)
  }

  /// Song results and folder albums can have only names. Saved albums without a MusicBrainz id get a server id.
  private func entry(for album: AlbumRef) -> AlbumRequest? {
    if let id = album.mbid, let found = requests?.first(where: { $0.mbid == id }) { return found }
    let artist = TitleKey.of(album.artistName), title = TitleKey.of(album.albumTitle)
    return requests?.first {
      TitleKey.of($0.artistName) == artist && TitleKey.of($0.title) == title
    }
  }

  /// Save-only additions don't start a lookup or need permission to notify about progress.
  public func request(_ album: AlbumRef, wishlistOnly: Bool = false) {
    let key = album.requestKey
    guard pending[key] == nil, entry(for: album)?.wishlistOnly != true else { return }
    pending[key] = .requesting
    if wishlistOnly {
      Task { await send(API.Wishlist.save(album), key: key) }
      return
    }
    notifier?.requested()
    let slow = Task { [weak self, clock] in
      do { try await clock.sleep(for: PendingRequest.slowAfter) } catch { return }
      guard let self, self.pending[key] == .requesting else { return }
      self.pending[key] = .lookingUp
    }
    Task {
      await send(API.Requests.request(album), key: key)
      slow.cancel()
    }
  }

  private func send(_ endpoint: Endpoint<AlbumRequest>, key: String) async {
    defer { pending[key] = nil }
    do {
      let made = try await api.send(endpoint)
      toast(Self.requestedMessage(made), false)
      if made.wishlistOnly == true {
        // The result only changes the personal list. Don't repeat any searches or start a progress poll.
        if requests?.contains(where: { $0.wishlistOnly != true }) == true {
          // A different mode's list may have arrived while this save was in flight. Never merge the two.
          await refresh()
          return
        }
        let loaded = requests != nil
        revision += 1
        requests = [made] + (requests ?? []).filter { $0.mbid != made.mbid }
        if !loaded { await refresh() }
        return
      }
      invalidate(CacheFamily.requested)
      // One is on its way now: asked for at once and then every 10 s, not after the minute the poll already waits.
      if poller != nil { startPolling() } else { await refresh() }
    } catch {
      if case APIError.server(409, _) = error { invalidate([.health, .requests]) }
      toast(error.localizedDescription, true)
    }
  }

  /// What a request's toast says: where it went (useRequestAlbum).
  static func requestedMessage(_ made: AlbumRequest) -> String {
    if made.wishlistOnly == true { return "Saved “\(made.title)” to your wishlist" }
    if made.approval == .waiting { return "Added to wishlist · “\(made.title)”. The library manager will search after admin approval" }
    return made.availability.state == .searching
      ? "Added to wishlist · “\(made.title)”. The library manager is searching for it"
      : "Added to wishlist · “\(made.title)”. The library manager will search on its schedule"
  }

  /// An admin's yes to a request waiting for approval: it goes to Manager.
  public func approve(_ request: AlbumRequest) async { await answer(request, yes: true) }

  /// An admin's no: whoever asked sees it declined.
  public func decline(_ request: AlbumRequest) async { await answer(request, yes: false) }

  private func answer(_ request: AlbumRequest, yes: Bool) async {
    guard request.wishlistOnly != true, answering[request.mbid] == nil else { return }
    answering[request.mbid] = yes
    defer { answering[request.mbid] = nil }
    // Hearing of the next one is plainly useful once an admin has answered one: the moment to ask to notify.
    notifier?.requested()
    do {
      let answered = try await api.send(yes ? API.Requests.approve(mbid: request.mbid) : API.Requests.decline(mbid: request.mbid))
      toast(Self.answeredMessage(answered, yes: yes), false)
      if yes { invalidate(CacheFamily.requested) }
    } catch {
      toast(error.localizedDescription, true)
    }
    await refresh()
  }

  /// "Approved “Heligoland”. The library manager is searching for it", "Declined “Heligoland”" (useAnswerRequest).
  static func answeredMessage(_ request: AlbumRequest, yes: Bool) -> String {
    guard yes else { return "Declined “\(request.title)”" }
    return request.availability.state == .searching
      ? "Approved “\(request.title)”. The library manager is searching for it"
      : "Approved “\(request.title)”. The library manager will search on its schedule"
  }

  /// Off the list at once, while its Undo lasts (`unhide(_:)` puts it back); `remove(_:)` once it has gone.
  public func hide(_ request: AlbumRequest) { removing.insert(removal(of: request).path) }
  public func unhide(_ request: AlbumRequest) { removing.remove(removal(of: request).path) }

  private func removal(of request: AlbumRequest) -> Endpoint<NoContent> {
    request.wishlistOnly == true ? API.Wishlist.remove(mbid: request.mbid) : API.Requests.remove(mbid: request.mbid)
  }

  /// A personal entry belongs only to this account. Removing a managed entry leaves its search running.
  public func remove(_ request: AlbumRequest) async {
    // Undo can outlive a permission change. Use the original row, even if the new list contains the same album.
    let personal = request.wishlistOnly == true
    let endpoint = removal(of: request)
    do {
      _ = try await api.send(endpoint)
      revision += 1
      requests?.removeAll { $0.mbid == request.mbid && ($0.wishlistOnly == true) == personal }
      if !personal { fresh.remove(request.mbid) }
    } catch {
      if case APIError.server(409, _) = error { invalidate([.health, .requests]) }
      toast(error.localizedDescription, true)
    }
    removing.remove(endpoint.path)
    if !personal { await refresh() }
  }

  /// A library album missing songs: what to ask Manager for, and how a request for it is doing (RequestRest). Nil
  /// for a complete album, the "Loose songs" bucket, or once the whole album is here.
  public func rest(of album: Album) -> (album: AlbumRef, availability: Availability)? {
    guard Self.canRequestRest(album) else { return nil }
    let ref = AlbumRef(mbid: album.mbid, artistName: album.artistName, albumTitle: album.title)
    let availability = entry(for: ref)?.availability ?? Availability(state: .noneValue)
    guard availability.state != .available else { return nil }
    return (ref, availability)
  }

  /// Songs are missing and it's a real album (canRequestRest).
  public static func canRequestRest(_ album: Album) -> Bool {
    album.albumType != "Loose" && (album.trackCount < album.totalTrackCount || album.mayBeIncomplete == true)
  }
}

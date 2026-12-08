import CarPlay
import PlayarrAPI
import PlayarrPlayer
import PlayarrUI
import UIKit

/// The car's templates for as long as it's connected (plan 12, "In the car"): the four tabs `CarCatalog` describes,
/// from the shelves `CarLibrary` fetches, and the system's Now Playing with Playarr's buttons.
///
/// The shelves are asked of the server when the car connects, when the account changes, and 10 minutes after they last
/// answered (a minute while the server's out of reach, so a car that connects with no signal tries again soon). What's playing, the mixes, the downloads and the heart change the tabs
/// from the shelves already here, at most twice a second. The same account's tabs are updated in place, so the driver
/// keeps their place; another account, or signing in or out, replaces them. Nothing here starts music by itself.
@MainActor
final class CarController: NSObject {
  private enum Shown: Equatable {
    case nothing, notSignedIn
    case tabs(AccountKey)
  }

  private let model: AppModel
  private let interface: CPInterfaceController
  private let artwork: CarArtwork
  private var running = false

  /// The server's shelves, and whose they are.
  private var shelves: CarShelves?
  private var shelvesOf: AccountKey?
  private var shown = Shown.nothing
  private var tabTemplates: [CarTab.Kind: CPListTemplate] = [:]
  private var shownTabs: [CarTab.Kind: CarTab] = [:]
  /// What was playing when the tabs were built (`PlaySource.href`, nil while paused), for their now-playing bars.
  private var shownPlaying: String?
  /// Now Playing's buttons as last set: whether there was a song, and whether it was a favorite.
  private var shownButtons: (song: Bool, favorite: Bool)?

  private var fetch: Task<Void, Never>?
  /// When the server's shelves last came back.
  private var fetched: ContinuousClock.Instant?
  private var pendingRebuild: Task<Void, Never>?
  private var timer: Task<Void, Never>?
  /// Each tab's pictures loading, so a tab rebuilt in place leaves the others' alone.
  private var tabImages: [CarTab.Kind: Task<Void, Never>] = [:]
  /// The pictures of lists pushed and Up Next, loading.
  private var listImages: [UUID: Task<Void, Never>] = [:]
  /// Whether the car's limits were made up once (CarPlay said 0), so it's logged once.
  private var limitsMadeUp = false

  init(model: AppModel, interface: CPInterfaceController) {
    self.model = model
    self.interface = interface
    artwork = CarArtwork(scale: interface.carTraitCollection.displayScale, theme: model.theme)
  }

  /// "Not signed in": nobody is, or the account's session failed to open. An empty list saying so, as an audio app may
  /// show only tab bar, list, grid, Now Playing, alert and action sheet templates. Never "open your iPhone" (Apple's
  /// guidelines).
  static func notSignedIn() -> CPListTemplate {
    let template = CPListTemplate(title: "Playarr", sections: [])
    template.emptyViewTitleVariants = ["Not signed in"]
    return template
  }

  func start() {
    running = true
    let now = CPNowPlayingTemplate.shared
    now.add(self)
    // Opens the account's session when the car started the app and the phone's window hasn't.
    _ = AppModelHolder.session()
    accountChanged()
    follow()
    timer = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(60))
        guard !Task.isCancelled else { return }
        self?.refreshIfDue()
      }
    }
  }

  func stop() {
    running = false
    for task in [fetch, pendingRebuild, timer] { task?.cancel() }
    cancelImages()
    let now = CPNowPlayingTemplate.shared
    now.remove(self)
    now.updateNowPlayingButtons([])
  }

  // MARK: Following the model

  /// Watches what the tabs and Now Playing show, once; each change re-arms it.
  private func follow() {
    guard running else { return }
    withObservationTracking {
      guard let session = model.session else { return }
      let queue = session.player.queue
      _ = queue.currentTrack
      _ = queue.playing
      _ = queue.source
      if let current = queue.currentTrack { _ = session.favorites.isFavorite(current.recordingId) }
      _ = session.mixes.mixes
      _ = session.player.downloads.manifest
    } onChange: { [weak self] in
      Task { @MainActor in self?.changed() }
    }
  }

  private func changed() {
    guard running else { return }
    follow()
    if model.session?.key != shelvesOf { accountChanged() } else { scheduleRebuild() }
  }

  /// Another account, or signed in or out: its tabs now, from what's kept, then the server's shelves.
  private func accountChanged() {
    fetch?.cancel()
    fetch = nil
    fetched = nil
    shelves = nil
    shelvesOf = model.session?.key
    cancelImages()
    artwork.forget()
    rebuild()
    guard let session = model.session else { return }
    Log.car.info("account \(session.key.accountId, privacy: .public) on server \(session.key.serverId, privacy: .public)")
    let key = session.key
    fetch = Task { [weak self] in
      let kept = await CarLibrary(session: session).keptShelves()
      guard let self, !Task.isCancelled else { return }
      guard self.model.session?.key == key else {
        // Another account's now; its own `accountChanged()` fetches for it.
        self.fetch = nil
        return
      }
      if self.shelves == nil {
        self.shelves = kept
        self.rebuild()
      }
      await self.fetchShelves(session)
    }
  }

  /// The server's shelves again, for the same account, once they're 10 minutes old (one while out of reach).
  private func refreshIfDue() {
    guard running, let session = model.session, fetch == nil, let fetched else { return }
    let due: Duration = shelves?.reachable == false ? .seconds(60) : .seconds(600)
    guard ContinuousClock.now - fetched >= due else { return }
    fetch = Task { [weak self] in await self?.fetchShelves(session) }
  }

  private func fetchShelves(_ session: AccountSession) async {
    let fresh = await CarLibrary(session: session).shelves()
    // Cancelled, a newer fetch is `fetch` now.
    guard !Task.isCancelled else { return }
    fetch = nil
    guard running, model.session?.key == session.key else { return }
    fetched = .now
    if !fresh.reachable { Log.car.info("server out of reach") }
    shelves = fresh
    rebuild()
  }

  /// A rebuild half a second from now, unless one is already on its way: a song change doesn't flicker the tabs.
  private func scheduleRebuild() {
    guard pendingRebuild == nil else { return }
    pendingRebuild = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(500))
      guard !Task.isCancelled else { return }
      self?.rebuild()
    }
  }

  // MARK: The tabs

  /// What the car allows, read now; made up where CarPlay says 0 (12 items, 4 sections, a cover per row at least),
  /// so the tabs are never empty for it.
  private func limits() -> CarLimits {
    let told = (items: Int(CPListTemplate.maximumItemCount), sections: Int(CPListTemplate.maximumSectionCount), covers: Int(CPMaximumNumberOfGridImages))
    let limits = CarLimits(items: told.items > 0 ? told.items : 12, sections: told.sections > 0 ? told.sections : 4, coversPerRow: max(1, told.covers))
    if !limitsMadeUp, told.items <= 0 || told.sections <= 0 || told.covers <= 0 {
      limitsMadeUp = true
      Log.car.info("limits made up: CarPlay said \(told.items, privacy: .public) items, \(told.sections, privacy: .public) sections, \(told.covers, privacy: .public) covers")
    }
    return limits
  }

  private func rebuild() {
    pendingRebuild?.cancel()
    pendingRebuild = nil
    guard running else { return }
    guard let session = model.session else {
      if shown != .notSignedIn {
        cancelImages()
        interface.setRootTemplate(Self.notSignedIn(), animated: false, completion: nil)
        shown = .notSignedIn
        tabTemplates = [:]
        shownTabs = [:]
      }
      updateNowPlaying(nil)
      return
    }
    let queue = session.player.queue
    var shelves = shelves ?? CarShelves()
    shelves.current = queue.currentTrack
    shelves.playing = queue.playing
    shelves.mixes = session.mixes.mixes ?? shelves.mixes
    shelves.downloads = session.player.downloads.downloads
    guard case .tabs(let tabs) = CarCatalog.screen(signedIn: true, shelves: shelves, limits: limits()) else { return }
    let playing = queue.playing ? queue.source?.href : nil
    let templates = templates(session)
    var pending: [CarTab.Kind: [CarPendingArt]] = [:]
    if shown == .tabs(session.key) {
      // The same account: only the tabs whose rows changed, in place.
      for tab in tabs where tab != shownTabs[tab.kind] || playing != shownPlaying {
        guard let list = tabTemplates[tab.kind] else { continue }
        let built = templates.sections(tab.sections)
        list.updateSections(built.sections)
        tabImages.removeValue(forKey: tab.kind)?.cancel()
        pending[tab.kind] = built.pending
      }
    } else {
      cancelImages()
      var lists: [CPListTemplate] = []
      tabTemplates = [:]
      for tab in tabs {
        let built = templates.list(for: tab)
        tabTemplates[tab.kind] = built.template
        lists.append(built.template)
        pending[tab.kind] = built.pending
      }
      interface.setRootTemplate(CPTabBarTemplate(templates: lists), animated: false, completion: nil)
      shown = .tabs(session.key)
    }
    shownTabs = Dictionary(uniqueKeysWithValues: tabs.map { ($0.kind, $0) })
    shownPlaying = playing
    updateNowPlaying(session)
    for (kind, art) in pending where !art.isEmpty {
      tabImages[kind] = load(art, session: session)
    }
  }

  private func templates(_ session: AccountSession) -> CarTemplates {
    let queue = session.player.queue
    let source = queue.playing ? queue.source : nil
    let downloads = session.player.downloads.downloads
    return CarTemplates(
      artwork: artwork, isPlaying: { CarCatalog.isPlaying($0, source: source, downloads: downloads) },
      perform: { [weak self] row, done in self?.perform(row, done) ?? done() })
  }

  /// How many covers load at once.
  private static let coversAtOnce = 6

  /// The pictures a template on the screen still needs, each put in as it comes: covers six at a time, mix covers
  /// (drawn on the main actor) one after another.
  private func load(_ pending: [CarPendingArt], session: AccountSession) -> Task<Void, Never> {
    let artwork = artwork
    let mixes = pending.filter { if case .mix = $0.art { true } else { false } }
    let covers = pending.filter { if case .mix = $0.art { false } else { true } }
    return Task {
      await withTaskGroup(of: Void.self) { group in
        if !mixes.isEmpty {
          group.addTask { for art in mixes { await Self.put(art, from: artwork, session: session) } }
        }
        var next = covers.makeIterator()
        for _ in 0..<Self.coversAtOnce {
          guard let art = next.next() else { break }
          group.addTask { await Self.put(art, from: artwork, session: session) }
        }
        while await group.next() != nil {
          guard !Task.isCancelled, let art = next.next() else { continue }
          group.addTask { await Self.put(art, from: artwork, session: session) }
        }
      }
    }
  }

  /// Loads a pushed list's pictures (or Up Next's), kept so leaving the car or another account stops them.
  private func loadForList(_ pending: [CarPendingArt], session: AccountSession) {
    guard !pending.isEmpty else { return }
    let id = UUID()
    let loading = load(pending, session: session)
    listImages[id] = loading
    Task { [weak self] in
      await loading.value
      self?.listImages[id] = nil
    }
  }

  private func cancelImages() {
    for task in tabImages.values { task.cancel() }
    for task in listImages.values { task.cancel() }
    tabImages = [:]
    listImages = [:]
  }

  private static func put(_ art: CarPendingArt, from artwork: CarArtwork, session: AccountSession) async {
    guard !Task.isCancelled, let image = await artwork.image(art.art, points: art.points, session: session), !Task.isCancelled else { return }
    art.apply(image)
  }

  // MARK: Rows

  private func perform(_ row: CarRow, _ done: CarDone) {
    switch row.action {
    case .play(let choice): play(choice, row: row.id, done)
    case .open(let list): open(list, done)
    case nil: done()
    }
  }

  /// Plays the row's choice, then shows Now Playing; a failure says why in an alert.
  private func play(_ choice: QuickPlay.Choice, row: String, _ done: CarDone) {
    let session = model.session
    Task {
      do throws(QuickPlay.Failure) {
        try await QuickPlay(session: session).play(choice)
        Log.car.info("played \(row, privacy: .public)")
        done()
        guard running, model.session?.key == session?.key else { return }
        showNowPlaying()
      } catch {
        Log.car.error("\(row, privacy: .public) didn't play: \(Self.kind(error), privacy: .public)")
        done()
        guard running, model.session?.key == session?.key else { return }
        alert(error)
      }
    }
  }

  /// Fetches the list, then pushes it; its rows' pictures load once it shows.
  private func open(_ list: CarList, _ done: CarDone) {
    guard let session = model.session else { return done() }
    let fit = limits()
    Task {
      let (sections, empty) = await Self.sections(of: list, session: session, limits: fit)
      done()
      guard running, model.session?.key == session.key else { return }
      let built = templates(session).list(title: CarCatalog.title(of: list), sections: sections, empty: empty)
      push(built.template)
      loadForList(built.pending, session: session)
    }
  }

  /// A list's rows, and what it says with none: its empty line, or that it couldn't load.
  private static func sections(of list: CarList, session: AccountSession, limits: CarLimits) async -> ([CarSection], String) {
    let library = CarLibrary(session: session)
    do {
      let sections: [CarSection] =
        switch list {
        case .favorites: CarCatalog.favorites(limits: limits)
        case .playlists: CarCatalog.playlists(await library.playlists(), limits: limits)
        case .artists: CarCatalog.artists(try await library.artists(), limits: limits)
        case .albums: CarCatalog.albums(try await library.albums(limit: limits.items), limits: limits)
        case .artist(let id, _): CarCatalog.artist(try await library.artist(id), limits: limits)
        }
      return (sections, CarCatalog.empty(list))
    } catch {
      Log.car.error("a list didn't load: \(String(describing: type(of: error)), privacy: .public)")
      return ([], CarCatalog.failed)
    }
  }

  // MARK: Templates on the stack

  private func push(_ template: CPTemplate) {
    interface.pushTemplate(template, animated: true) { _, error in
      if error != nil { Log.car.error("a template couldn't be pushed") }
    }
  }

  /// Now Playing on top: pushed, unless it's there already (or the system showed it).
  private func showNowPlaying() {
    let now = CPNowPlayingTemplate.shared
    guard interface.topTemplate !== now else { return }
    if interface.templates.contains(where: { $0 === now }) {
      interface.pop(to: now, animated: true, completion: nil)
    } else {
      push(now)
    }
  }

  /// The failure's text and OK. Never a word about the phone: signed out says so plainly.
  private func alert(_ failure: QuickPlay.Failure) {
    let text = failure == .signedOut ? "Not signed in." : failure.localizedDescription
    let alert = CPAlertTemplate(titleVariants: [text], actions: [CPAlertAction(title: "OK", style: .cancel, handler: Self.dismissing(interface))])
    let interface = interface
    Task {
      if interface.presentedTemplate != nil { _ = try? await interface.dismissTemplate(animated: false) }
      _ = try? await interface.presentTemplate(alert, animated: true)
    }
  }

  /// OK's handler, not the main actor's (conventions §5): it hops there to close the alert.
  nonisolated private static func dismissing(_ interface: CPInterfaceController) -> (CPAlertAction) -> Void {
    { _ in Task { @MainActor in interface.dismissTemplate(animated: true, completion: nil) } }
  }

  /// A failure's kind for the log, never the names in it.
  private static func kind(_ failure: QuickPlay.Failure) -> String {
    switch failure {
    case .signedOut: "signed out"
    case .noFavorites: "no favorites"
    case .nothingPlaying: "nothing playing"
    case .emptyLibrary: "empty library"
    case .notDownloaded: "not downloaded"
    case .notFound: "not found"
    case .unreachable: "unreachable"
    case .server: "server"
    }
  }

  // MARK: Now Playing

  /// Up Next when something's coming, the album artist's button when there's a song, and ♥ and Start radio.
  private func updateNowPlaying(_ session: AccountSession?) {
    let now = CPNowPlayingTemplate.shared
    let queue = session?.player.queue
    let current = queue?.currentTrack
    now.isUpNextButtonEnabled = queue.map { !UpNextPreview.entries($0, count: 1).isEmpty } ?? false
    now.isAlbumArtistButtonEnabled = current != nil
    let favorite = current.map { session?.favorites.isFavorite($0.recordingId) ?? false } ?? false
    let buttons = (song: current != nil, favorite: favorite)
    guard shownButtons.map({ $0 != buttons }) ?? true else { return }
    shownButtons = buttons
    let like = CPNowPlayingImageButton(image: Self.symbol(favorite ? "heart.fill" : "heart"), handler: Self.tapped(self) { $0.toggleLike() })
    let radio = CPNowPlayingImageButton(image: Self.symbol("dot.radiowaves.left.and.right"), handler: Self.tapped(self) { $0.startRadio() })
    like.isEnabled = current != nil
    radio.isEnabled = current != nil
    now.updateNowPlayingButtons([like, radio])
  }

  private static func symbol(_ name: String) -> UIImage { UIImage(systemName: name) ?? UIImage() }

  /// A Now Playing button's handler, not the main actor's (conventions §5): it hops there to the controller.
  nonisolated private static func tapped(
    _ controller: CarController, _ action: @escaping @MainActor @Sendable (CarController) -> Void
  ) -> (CPNowPlayingButton) -> Void {
    { [weak controller] _ in
      Task { @MainActor in
        if let controller { action(controller) }
      }
    }
  }

  /// ♥ on the song playing, or off.
  private func toggleLike() {
    guard let session = model.session, let track = session.player.queue.currentTrack else { return }
    Task {
      await session.favorites.toggle(track)
      updateNowPlaying(model.session)
    }
  }

  private func startRadio() {
    let session = model.session
    Task {
      do throws(QuickPlay.Failure) {
        try await QuickPlay(session: session).play(.radioFromCurrent)
      } catch {
        Log.car.error("radio didn't start: \(Self.kind(error), privacy: .public)")
        guard running, model.session?.key == session?.key else { return }
        alert(error)
      }
    }
  }

  /// Up Next: the songs coming, as many as the car lists, each playing from there.
  private func showUpNext() {
    guard let session = model.session else { return }
    let points = CPListItem.maximumImageSize.width
    var pending: [CarPendingArt] = []
    let items = UpNextPreview.entries(session.player.queue, count: limits().items).map { entry in
      let art = CarArt.cover(entry.track.coverUrl)
      let item = CPListItem(text: entry.track.title, detailText: entry.track.artistName, image: artwork.placeholder(art, points: points))
      let (orderPos, trackId) = (entry.orderPos, entry.track.id)
      item.handler = CarTemplates.selecting { [weak self] done in
        self?.jump(to: orderPos, trackId: trackId)
        done()
      }
      if artwork.needsLoading(art, points: points) {
        pending.append(CarPendingArt(art: art, points: points) { [weak item] image in item?.setImage(image) })
      }
      return item
    }
    let template = CPListTemplate(title: "Up next", sections: items.isEmpty ? [] : [CPListSection(items: items)])
    template.emptyViewTitleVariants = [CarCatalog.nothingUpNext]
    push(template)
    loadForList(pending, session: session)
  }

  /// Plays from a song in Up Next, if it's still where it was, and goes back to Now Playing.
  private func jump(to orderPos: Int, trackId: Int) {
    guard let player = model.session?.player else { return }
    let queue = player.queue
    if queue.order.indices.contains(orderPos), queue.queue.indices.contains(queue.order[orderPos]),
      queue.queue[queue.order[orderPos]].id == trackId
    {
      player.jump(to: orderPos)
    }
    showNowPlaying()
  }

  /// The album artist's button: the artist's albums, the one playing among them.
  private func showAlbumArtist() {
    guard let track = model.session?.player.queue.currentTrack else { return }
    open(.artist(id: track.artistId, name: track.artistName), CarDone {})
  }
}

extension CarController: CPNowPlayingTemplateObserver {
  // The protocol isn't the main actor's: CarPlay calls these on the main thread, and they hop there explicitly.
  nonisolated func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
    Task { @MainActor in self.showUpNext() }
  }

  nonisolated func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
    Task { @MainActor in self.showAlbumArtist() }
  }
}

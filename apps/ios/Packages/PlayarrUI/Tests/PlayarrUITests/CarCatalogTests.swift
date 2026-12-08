import Foundation
import PlayarrAPI
import PlayarrPlayer
import Testing
@testable import PlayarrUI

/// Plan 12's "In the car": what each CarPlay screen shows, against the demo library.
@MainActor @Suite struct CarCatalogTests {
  struct Missing: Error {}

  let roomy = CarLimits(items: 100, sections: 10, coversPerRow: 8)
  var shelves: CarShelves {
    CarShelves(
      reachable: true, current: nil, playing: false, heardLately: Demo.albums, recentlyAdded: Demo.albums.reversed(),
      mixes: [Demo.mix], downloads: [])
  }

  private var dummyPin: PinnedDownload {
    PinnedDownload(key: "album:80", title: "Dummy", subtitle: "Portishead", coverUrl: "/art/album/80/cover", href: "/albums/80", tracks: Demo.dummyTracks)
  }

  private func mood(_ kind: MixKind, _ title: String) -> MixSummary {
    var mix = Demo.mix
    mix.key = kind.rawValue
    mix.kind = kind
    mix.title = title
    return mix
  }

  private func tab(_ kind: CarTab.Kind, _ shelves: CarShelves? = nil, limits: CarLimits? = nil) throws -> CarTab {
    guard case .tabs(let tabs) = CarCatalog.screen(signedIn: true, shelves: shelves ?? self.shelves, limits: limits ?? roomy),
      let tab = tabs.first(where: { $0.kind == kind })
    else {
      Issue.record("no \(kind) tab")
      throw Missing()
    }
    return tab
  }

  private func firstRows(_ kind: CarTab.Kind, _ shelves: CarShelves? = nil) throws -> [CarRow] {
    guard let first = try tab(kind, shelves).sections.first else {
      Issue.record("\(kind) has no sections")
      throw Missing()
    }
    return first.rows
  }

  /// Every row a tab holds, list rows and covers alike.
  private func allRows(_ tab: CarTab) -> [CarRow] { tab.sections.flatMap(\.rows) }

  @Test func nobodySignedIn() {
    #expect(CarCatalog.screen(signedIn: false, shelves: shelves, limits: roomy) == .notSignedIn)
  }

  @Test func fourTabsInOrder() throws {
    guard case .tabs(let tabs) = CarCatalog.screen(signedIn: true, shelves: shelves, limits: roomy) else {
      Issue.record()
      return
    }
    #expect(tabs.map(\.kind) == [.home, .mixes, .library, .downloads])
    #expect(tabs.map(\.title) == ["Home", "Mixes", "Library", "Downloads"])
    #expect(tabs.map(\.symbol) == ["house", "sparkles", "square.stack", "arrow.down.circle"])
  }

  @Test func homeStartsWithOneTapToMusic() throws {
    let home = try tab(.home)
    guard case .rows(let header, let rows) = home.sections[0] else {
      Issue.record()
      return
    }
    #expect(header == nil)
    #expect(rows.map(\.title) == ["Feeling lucky", "Play my Favorites"])
    #expect(rows.map(\.action) == [.play(.feelingLucky), .play(.favorites(shuffle: false))])
    #expect(rows.map(\.art) == [.symbol("dice"), .symbol("heart")])
    #expect(home.sections.dropFirst().map(\.title) == ["Jump back in", "Recently added"])
  }

  @Test func coversPlayTheirAlbumFromTheStart() throws {
    let home = try tab(.home)
    guard case .covers(let title, let covers) = home.sections[1] else {
      Issue.record()
      return
    }
    #expect(title == "Jump back in")
    #expect(covers.map(\.title) == Demo.albums.map(\.title))
    #expect(covers.first?.subtitle == "Massive Attack")
    #expect(covers.first?.art == .cover("/art/album/70/cover"))
    #expect(covers.first?.action == .play(.album(id: 70, title: "Mezzanine", artist: "Massive Attack", shuffle: false)))
  }

  @Test func emptyShelvesAreLeftOut() throws {
    var bare = shelves
    bare.heardLately = []
    #expect(try tab(.home, bare).sections.dropFirst().map(\.title) == ["Recently added"])
    bare.recentlyAdded = []
    #expect(try tab(.home, bare).sections.count == 1)
  }

  @Test func resumeWhenSomethingsPaused() throws {
    var paused = shelves
    paused.current = Demo.dummyTracks[0]
    let rows = try firstRows(.home, paused)
    #expect(rows.last?.title == "Resume")
    #expect(rows.last?.subtitle == "\(Demo.dummyTracks[0].title) · \(Demo.dummyTracks[0].artistName)")
    #expect(rows.last?.art == .cover(Demo.dummyTracks[0].coverUrl))
    #expect(rows.last?.action == .play(.resume))
    paused.playing = true
    #expect(try firstRows(.home, paused).map(\.title) == ["Feeling lucky", "Play my Favorites"])
  }

  @Test func mixesSplitMadeForYouFromMoods() throws {
    var withMoods = shelves
    // Moods in the server's own order: the car lists them Chill, Deep focus, Energy boost, Wind down.
    withMoods.mixes = [mood(.winddown, "Wind down"), Demo.mix, mood(.energy, "Energy boost"), mood(.chill, "Chill"), mood(.focus, "Deep focus")]
    let mixes = try tab(.mixes, withMoods)
    #expect(mixes.sections.map(\.title) == ["Made for you", "Moods"])
    guard case .rows(_, let made) = mixes.sections[0], case .rows(_, let moods) = mixes.sections[1] else {
      Issue.record()
      return
    }
    #expect(made.map(\.title) == ["Your vibes"])
    #expect(made.map(\.subtitle) == ["Massive Attack and more"])
    #expect(made.map(\.art) == [.mix(Demo.mix)])
    #expect(made.map(\.action) == [.play(.mix(key: "vibes", title: "Your vibes"))])
    #expect(moods.map(\.title) == ["Chill", "Deep focus", "Energy boost", "Wind down"])
    #expect(moods.first?.action == .play(.mix(key: "chill", title: "Chill")))
  }

  @Test func everyMixMadeForYouIsListed() throws {
    var many = shelves
    many.mixes = (1...12).map { n in
      var mix = Demo.mix
      mix.key = "genre-\(n)"
      mix.kind = .genre
      mix.title = "Genre \(n)"
      return mix
    }
    let made = try tab(.mixes, many).sections
    #expect(made.map(\.title) == ["Made for you"])
    #expect(made.first?.rows.count == 12)
  }

  @Test func madeForYouLeavesRoomForTheMoods() throws {
    var many = shelves
    many.mixes = (1...12).map { n in
      var mix = Demo.mix
      mix.key = "genre-\(n)"
      mix.kind = .genre
      mix.title = "Genre \(n)"
      return mix
    } + [mood(.chill, "Chill"), mood(.focus, "Deep focus")]
    let sections = try tab(.mixes, many, limits: CarLimits(items: 6, sections: 10, coversPerRow: 8)).sections
    #expect(sections.map(\.title) == ["Made for you", "Moods"])
    #expect(sections.map(\.rows.count) == [4, 2])
    // Room for the moods alone: Made for you gives way.
    let moodsOnly = try tab(.mixes, many, limits: CarLimits(items: 2, sections: 10, coversPerRow: 8)).sections
    #expect(moodsOnly.map(\.title) == ["Moods"])
    // One section only: Made for you, first, keeps it.
    let one = try tab(.mixes, many, limits: CarLimits(items: 6, sections: 1, coversPerRow: 8)).sections
    #expect(one.map(\.title) == ["Made for you"])
    #expect(one.first?.rows.count == 6)
  }

  @Test func onlyMoodsOrNoMixesAtAll() throws {
    var onlyMoods = shelves
    onlyMoods.mixes = [mood(.chill, "Chill")]
    #expect(try tab(.mixes, onlyMoods).sections.map(\.title) == ["Moods"])
    var none = shelves
    none.mixes = []
    let rows = try firstRows(.mixes, none)
    #expect(rows.map(\.title) == [PageLines.mixes.title])
    #expect(rows.first?.subtitle == PageLines.mixes.hint)
    #expect(rows.first?.action == nil)
  }

  @Test func libraryRowsOpenLists() throws {
    let rows = try firstRows(.library)
    #expect(rows.map(\.title) == ["Favorites", "Playlists", "Artists", "Albums"])
    #expect(rows.map(\.action) == [.open(.favorites), .open(.playlists), .open(.artists), .open(.albums)])
    #expect(rows.map(\.art) == [.symbol("heart"), .symbol("music.note.list"), .symbol("music.mic"), .symbol("square.stack")])
  }

  @Test func downloadsPlayOrSayNone() throws {
    let none = try firstRows(.downloads)
    #expect(none.map(\.title) == ["Nothing in the record bag yet."])
    #expect(none.first?.action == nil)
    var kept = shelves
    kept.downloads = [dummyPin]
    let row = try #require(try firstRows(.downloads, kept).first)
    #expect(row.action == .play(.download(key: "album:80", title: "Dummy", shuffle: false)))
    #expect(row.subtitle == "Portishead")
    #expect(row.art == .cover("/art/album/80/cover"))
    #expect(row.id == "download:album:80")
  }

  @Test func outOfReachSaysSoButDownloadsGoOn() throws {
    var away = shelves
    away.reachable = false
    away.downloads = [dummyPin]
    for kind in [CarTab.Kind.home, .mixes, .library] {
      let sections = try tab(kind, away).sections
      #expect(sections.count == 1)
      #expect(sections.first?.rows.map(\.title) == ["Can’t reach your server."])
      #expect(sections.first?.rows.first?.subtitle == "Downloads still play.")
      #expect(sections.first?.rows.first?.action == nil)
    }
    #expect(try firstRows(.downloads, away).first?.title == "Dummy")
  }

  @Test func rowIDsAreUniqueInEachTab() throws {
    var full = shelves
    full.current = Demo.dummyTracks[0]
    full.mixes = [Demo.mix, mood(.chill, "Chill")]
    full.downloads = [dummyPin]
    // The same album heard lately and added recently, and twice in one shelf.
    full.heardLately = Demo.albums + [Demo.albums[0]]
    for kind in [CarTab.Kind.home, .mixes, .library, .downloads] {
      let ids = allRows(try tab(kind, full)).map(\.id)
      #expect(Set(ids).count == ids.count, "\(kind): \(ids)")
    }
    let home = try tab(.home, full)
    #expect(allRows(home).map(\.id).prefix(4) == ["lucky", "favorites", "resume", "heard:album:70"])
    #expect(try firstRows(.mixes, full).first?.id == "mix:vibes")
  }

  @Test func sectionsStopAtTheCarsLimit() throws {
    let tight = CarLimits(items: 100, sections: 2, coversPerRow: 8)
    let home = try tab(.home, limits: tight)
    #expect(home.sections.map(\.title) == [nil, "Jump back in"])
  }

  @Test func aRowOfCoversStopsAtTheCarsLimit() throws {
    let tight = CarLimits(items: 100, sections: 10, coversPerRow: 2)
    guard case .covers(_, let covers) = try tab(.home, limits: tight).sections[1] else {
      Issue.record()
      return
    }
    #expect(covers.count == 2)
  }

  /// Each list row counts as one item towards `items`, and so does a whole row of covers (one `CPListImageRowItem`),
  /// however many covers it holds.
  @Test func itemsCountEachListRowAndEachRowOfCoversAcrossATemplate() throws {
    // Feeling lucky, Play my Favorites, Jump back in's three covers, Recently added's three.
    let four = try tab(.home, limits: CarLimits(items: 4, sections: 10, coversPerRow: 8))
    #expect(four.sections.map(\.rows.count) == [2, 3, 3])
    // The items run out after Jump back in: Recently added is left out rather than shown empty.
    let three = try tab(.home, limits: CarLimits(items: 3, sections: 10, coversPerRow: 8))
    #expect(three.sections.map(\.title) == [nil, "Jump back in"])
    #expect(three.sections.map(\.rows.count) == [2, 3])
    let two = try tab(.home, limits: CarLimits(items: 2, sections: 10, coversPerRow: 8))
    #expect(two.sections.map(\.rows.count) == [2])

    let tight = CarLimits(items: 3, sections: 2, coversPerRow: 2)
    let tenArtists = (1...10).map { id in
      var artist = Demo.artist
      artist.id = id
      return artist
    }
    #expect(CarCatalog.artists(tenArtists, limits: tight).flatMap(\.rows).count == 3)
    #expect(CarCatalog.albums(Demo.albums, limits: CarLimits(items: 2, sections: 2, coversPerRow: 2)).flatMap(\.rows).count == 2)
    var many = shelves
    many.downloads = (1...10).map { PinnedDownload(key: "album:\($0)", title: "Album \($0)", href: "/albums/\($0)", tracks: []) }
    #expect(allRows(try tab(.downloads, many, limits: tight)).count == 3)
  }

  @Test func aRowSeenBeforeInTheTemplateIsLeftOut() {
    let rows = CarCatalog.albums(Demo.albums + Demo.albums, limits: roomy).flatMap(\.rows)
    #expect(rows.map(\.id) == ["album:70", "album:71", "album:80"])
  }

  /// A row cut by a limit was never shown, so the same row further down the template still is.
  @Test func aRowCutByALimitStillShowsLaterInTheTemplate() {
    let a = CarRow(id: "a", title: "A")
    let b = CarRow(id: "b", title: "B")
    let sections = CarCatalog.fitted(
      [.covers(title: "Covers", [a, b]), .rows(header: "List", [b, a, b])], to: CarLimits(items: 10, sections: 10, coversPerRow: 1))
    #expect(sections.map { $0.rows.map(\.id) } == [["a"], ["b"]])
  }

  /// No room at all: no sections, which the car shows as the template's empty view; no covers per row: no rows of covers.
  @Test func noRoomLeavesNothingOut() throws {
    for none in [CarLimits(items: 0, sections: 0, coversPerRow: 0), CarLimits(items: -1, sections: -1, coversPerRow: -1)] {
      #expect(try tab(.home, limits: none).sections.isEmpty)
      #expect(CarCatalog.artists(Demo.artists, limits: none).isEmpty)
      #expect(CarCatalog.favorites(limits: none).isEmpty)
    }
    let noCovers = try tab(.home, limits: CarLimits(items: 100, sections: 10, coversPerRow: 0))
    #expect(noCovers.sections.map(\.title) == [nil])
  }

  @Test func sortsAreStable() {
    func artist(_ id: Int, _ name: String, sortName: String) -> Artist {
      var artist = Demo.artist
      artist.id = id
      artist.name = name
      artist.sortName = sortName
      return artist
    }
    let artists = [artist(3, "The Beta", sortName: "Beta"), artist(2, "Beta", sortName: "Beta"), artist(1, "Beta", sortName: "Beta")]
    #expect(CarCatalog.artists(artists, limits: roomy).flatMap(\.rows).map(\.id) == ["artist:1", "artist:2", "artist:3"])

    func album(_ id: Int, _ title: String, year: Int?) -> Album {
      var album = Demo.albums[0]
      album.id = id
      album.title = title
      album.year = year
      return album
    }
    var detail = Demo.artistDetail(Demo.artist)
    detail.albums = [album(5, "B", year: nil), album(4, "B", year: 1994), album(3, "A", year: 1994), album(2, "B", year: 1994), album(1, "Z", year: 1998)]
    #expect(CarCatalog.artist(detail, limits: roomy).flatMap(\.rows).map(\.id) == ["album:1", "album:3", "album:2", "album:4", "album:5"])
  }

  @Test func theLists() {
    #expect(CarCatalog.favorites(limits: roomy).flatMap(\.rows).map(\.title) == ["Play", "Shuffle"])
    #expect(CarCatalog.favorites(limits: roomy).flatMap(\.rows).map(\.action) == [.play(.favorites(shuffle: false)), .play(.favorites(shuffle: true))])
    #expect(CarCatalog.playlists([Demo.playlist], limits: roomy).flatMap(\.rows).first?.action == .play(.playlist(id: Demo.playlist.id, name: Demo.playlist.name, shuffle: false)))
    #expect(CarCatalog.playlists([Demo.playlist], limits: roomy).flatMap(\.rows).first?.subtitle == "2 songs")
    #expect(CarCatalog.albums(Demo.albums, limits: roomy).flatMap(\.rows).map(\.title) == ["Mezzanine", "Protection", "Dummy"])
  }

  @Test func artistsAToZThenTheirAlbumsNewestFirst() throws {
    let artists = CarCatalog.artists([Demo.otherArtist, Demo.artist], limits: roomy).flatMap(\.rows)
    #expect(artists.map(\.title) == ["Massive Attack", "Portishead"])
    #expect(artists.map(\.subtitle) == ["2 albums", "1 album"])
    #expect(artists.first?.action == .open(.artist(id: 7, name: "Massive Attack")))
    #expect(artists.first?.art == .cover(Demo.artist.imageUrl))

    let albums = CarCatalog.artist(Demo.artistDetail(Demo.artist), limits: roomy).flatMap(\.rows)
    #expect(albums.map(\.title) == ["Mezzanine", "Protection"])
    #expect(albums.first?.action == .play(.album(id: 70, title: "Mezzanine", artist: "Massive Attack", shuffle: false)))
    #expect(albums.allSatisfy { if case .play(.album) = $0.action { true } else { false } })
  }

  @Test func listTitlesAndWhatAnEmptyListSays() {
    #expect(CarList.allNamed.map(CarCatalog.title(of:)) == ["Favorites", "Playlists", "Artists", "Albums", "Massive Attack"])
    #expect(CarCatalog.empty(.playlists) == "Make a playlist for a mood, a trip or a friend.")
    #expect(CarCatalog.empty(.artists) == "Nobody on the roster yet.")
    #expect(CarCatalog.empty(.albums) == "Your crates are empty.")
    #expect(CarCatalog.empty(.artist(id: 7, name: "Massive Attack")) == "Nothing by Massive Attack here yet.")
    #expect(CarCatalog.failed == "The needle skipped.")
    #expect(CarCatalog.nothingUpNext == "The deck’s empty.")
    // Never asks the driver to pick up the phone.
    for list in CarList.allNamed {
      #expect(!CarCatalog.empty(list).localizedCaseInsensitiveContains("iphone"))
      #expect(!CarCatalog.empty(list).localizedCaseInsensitiveContains("open"))
    }
  }

  @Test func theRowPlayingWhatsPlaying() throws {
    let album = CarCatalog.albumRow(try #require(Demo.albums.first))
    let mix = CarCatalog.mixRow(Demo.mix)
    let playlist = try #require(CarCatalog.playlists([Demo.playlist], limits: roomy).first?.rows.first)
    let download = try #require(CarCatalog.downloads([dummyPin]).first?.rows.first)
    let albumSource = PlaySource(label: "", href: "/albums/\(Demo.albums[0].id)")
    #expect(CarCatalog.isPlaying(album, source: albumSource, downloads: []))
    #expect(!CarCatalog.isPlaying(album, source: PlaySource(label: "", href: "/albums/1"), downloads: []))
    #expect(!CarCatalog.isPlaying(album, source: nil, downloads: []))
    #expect(CarCatalog.isPlaying(mix, source: PlaySource(label: "", href: "/mixes/\(Demo.mix.key)"), downloads: []))
    #expect(CarCatalog.isPlaying(playlist, source: PlaySource(label: "", href: "/playlists/\(Demo.playlist.id)"), downloads: []))
    #expect(CarCatalog.isPlaying(download, source: PlaySource(label: "", href: "/albums/80"), downloads: [dummyPin]))
    #expect(!CarCatalog.isPlaying(download, source: PlaySource(label: "", href: "/albums/80"), downloads: []))
    let lucky = try #require(CarCatalog.home(shelves).first?.rows.first)
    #expect(!CarCatalog.isPlaying(lucky, source: PlaySource(label: "", href: "/"), downloads: []))
  }
}

extension CarList {
  fileprivate static let allNamed: [CarList] = [.favorites, .playlists, .artists, .albums, .artist(id: 7, name: "Massive Attack")]
}

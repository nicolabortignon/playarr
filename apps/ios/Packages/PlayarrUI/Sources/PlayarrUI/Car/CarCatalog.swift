import Foundation
import PlayarrAPI
import PlayarrPlayer

/// What every CarPlay screen shows, as values (plan 12, "In the car"): the four tabs and the lists their rows open,
/// cut to what the car allows (`CarLimits`). The app's `CarController` turns them into templates.
public enum CarCatalog {
  /// Not signed in, or the four tabs: Home, Mixes, Library and Downloads. Out of reach, the first three say so in one
  /// row and Downloads goes on.
  public static func screen(signedIn: Bool, shelves: CarShelves, limits: CarLimits) -> CarScreen {
    guard signedIn else { return .notSignedIn }
    let away = [CarSection.rows(header: nil, [unreachable])]
    func tab(_ kind: CarTab.Kind, _ title: String, _ symbol: String, _ sections: [CarSection]) -> CarTab {
      CarTab(kind: kind, title: title, symbol: symbol, sections: fitted(sections, to: limits))
    }
    return .tabs([
      tab(.home, "Home", "house", shelves.reachable ? home(shelves) : away),
      tab(.mixes, "Mixes", "sparkles", shelves.reachable ? mixes(shelves.mixes) : away),
      tab(.library, "Library", "square.stack", shelves.reachable ? library : away),
      tab(.downloads, "Downloads", "arrow.down.circle", downloads(shelves.downloads)),
    ])
  }

  // MARK: The lists a row opens

  /// Favorites: Play and Shuffle.
  public static func favorites() -> [CarSection] {
    [
      .rows(header: nil, [
        CarRow(id: "favorites:play", title: "Play", art: .symbol("play.fill"), action: .play(.favorites(shuffle: false))),
        CarRow(id: "favorites:shuffle", title: "Shuffle", art: .symbol("shuffle"), action: .play(.favorites(shuffle: true))),
      ])
    ]
  }

  /// The playlists in the order given, each playing from its first song.
  public static func playlists(_ playlists: [PlaylistSummary], limits: CarLimits) -> [CarSection] {
    let rows = playlists.map {
      CarRow(
        id: "playlist:\($0.id)", title: $0.name, subtitle: Format.plural($0.trackCount, "song"), art: .cover($0.cover.url),
        action: .play(.playlist(id: $0.id, name: $0.name, shuffle: false)))
    }
    return fitted([.rows(header: nil, rows)], to: limits)
  }

  /// The artists A to Z (by `sortName`), each opening its albums. The car's list stops at its limit; Siri reaches the
  /// rest.
  public static func artists(_ artists: [Artist], limits: CarLimits) -> [CarSection] {
    let rows = artists.sorted { $0.sortName.localizedStandardCompare($1.sortName) == .orderedAscending }.map {
      CarRow(
        id: "artist:\($0.id)", title: $0.name, subtitle: Format.plural($0.albumCount, "album"), art: .cover($0.imageUrl),
        action: .open(.artist(id: $0.id, name: $0.name)))
    }
    return fitted([.rows(header: nil, rows)], to: limits)
  }

  /// The albums in the order given (`CarLibrary` asks for the recently added first), each playing from the start.
  public static func albums(_ albums: [Album], limits: CarLimits) -> [CarSection] {
    fitted([.rows(header: nil, albums.map { albumRow($0) })], to: limits)
  }

  /// An artist's albums, newest first (by year; those without one last).
  public static func artist(_ detail: ArtistDetail, limits: CarLimits) -> [CarSection] {
    let albums = detail.albums.sorted { ($0.year ?? .min) > ($1.year ?? .min) }
    return fitted([.rows(header: nil, albums.map { albumRow($0, subtitle: $0.year.map(String.init)) })], to: limits)
  }

  // MARK: The tabs

  /// Feeling lucky, Play my Favorites and Resume (when something's paused), then the covers heard lately and added
  /// lately.
  static func home(_ shelves: CarShelves) -> [CarSection] {
    var quick = [
      CarRow(id: "lucky", title: "Feeling lucky", art: .symbol("dice"), action: .play(.feelingLucky)),
      CarRow(id: "favorites", title: "Play my Favorites", art: .symbol("heart"), action: .play(.favorites(shuffle: false))),
    ]
    if let current = shelves.current, !shelves.playing {
      quick.append(
        CarRow(
          id: "resume", title: "Resume", subtitle: "\(current.title) · \(current.artistName)", art: .cover(current.coverUrl),
          action: .play(.resume)))
    }
    var sections = [CarSection.rows(header: nil, quick)]
    if !shelves.heardLately.isEmpty {
      sections.append(.covers(title: "Jump back in", shelves.heardLately.map { albumRow($0, in: "heard") }))
    }
    if !shelves.recentlyAdded.isEmpty {
      sections.append(.covers(title: "Recently added", shelves.recentlyAdded.map { albumRow($0, in: "added") }))
    }
    return sections
  }

  /// Every mix made for this account, then the mood mixes, each a list; none yet says they're on their way.
  static func mixes(_ mixes: [MixSummary]) -> [CarSection] {
    guard !mixes.isEmpty else {
      return [.rows(header: nil, [CarRow(id: "empty:mixes", title: PageLines.mixes.title, subtitle: PageLines.mixes.hint)])]
    }
    let moods = mixes.filter { moodKinds.contains($0.kind) }
    let made = mixes.filter { !moodKinds.contains($0.kind) }
    var sections: [CarSection] = []
    if !made.isEmpty { sections.append(.rows(header: "Made for you", made.map(mixRow))) }
    if !moods.isEmpty { sections.append(.rows(header: "Moods", moods.map(mixRow))) }
    return sections
  }

  static let moodKinds: Set<MixKind> = [.chill, .focus, .energy, .winddown]

  static let library: [CarSection] = [
    .rows(header: nil, [
      CarRow(id: "list:favorites", title: "Favorites", art: .symbol("heart"), action: .open(.favorites)),
      CarRow(id: "list:playlists", title: "Playlists", art: .symbol("music.note.list"), action: .open(.playlists)),
      CarRow(id: "list:artists", title: "Artists", art: .symbol("music.mic"), action: .open(.artists)),
      CarRow(id: "list:albums", title: "Albums", art: .symbol("square.stack"), action: .open(.albums)),
    ])
  ]

  /// What's downloaded to this device, each playing from its download; none says so.
  static func downloads(_ downloads: [PinnedDownload]) -> [CarSection] {
    guard !downloads.isEmpty else {
      return [.rows(header: nil, [CarRow(id: "empty:downloads", title: PageLines.downloads.title)])]
    }
    let rows = downloads.map {
      CarRow(
        id: "download:\($0.key)", title: $0.title, subtitle: $0.subtitle, art: .cover($0.coverUrl),
        action: .play(.download(key: $0.key, title: $0.title, shuffle: false)))
    }
    return [.rows(header: nil, rows)]
  }

  /// Home, Mixes and Library out of reach.
  static let unreachable = CarRow(
    id: "unreachable", title: QuickPlay.Failure.unreachable.localizedDescription, subtitle: "Downloads still play.")

  // MARK: Rows and limits

  /// An album playing from the start; `section` keeps its id apart from the same album in another section.
  static func albumRow(_ album: Album, in section: String? = nil, subtitle: String? = nil) -> CarRow {
    CarRow(
      id: [section, "album:\(album.id)"].compactMap(\.self).joined(separator: ":"), title: album.title,
      subtitle: subtitle ?? album.artistName, art: .cover(album.coverUrl),
      action: .play(.album(id: album.id, title: album.title, artist: album.artistName, shuffle: false)))
  }

  static func mixRow(_ mix: MixSummary) -> CarRow {
    CarRow(id: "mix:\(mix.key)", title: mix.title, subtitle: mix.subtitle, art: .mix(mix), action: .play(.mix(key: mix.key, title: mix.title)))
  }

  /// `sections` cut to the car's limits, in order: at most `limits.sections` sections and `limits.items` items across
  /// them all, each list row counting as one item and a whole row of covers as one (CarPlay's `CPListImageRowItem`),
  /// however many covers it holds; a row of covers holds at most `limits.coversPerRow`. A row seen before in the
  /// template (by id) is left out, and so is a section left with no rows.
  static func fitted(_ sections: [CarSection], to limits: CarLimits) -> [CarSection] {
    var items = max(0, limits.items)
    var seen = Set<String>()
    var kept: [CarSection] = []
    for section in sections {
      guard kept.count < limits.sections, items > 0 else { break }
      var rows = section.rows.filter { seen.insert($0.id).inserted }
      if case .covers = section {
        rows = Array(rows.prefix(max(0, limits.coversPerRow)))
        guard !rows.isEmpty else { continue }
        items -= 1
      } else {
        rows = Array(rows.prefix(items))
        guard !rows.isEmpty else { continue }
        items -= rows.count
      }
      switch section {
      case .rows(let header, _): kept.append(.rows(header: header, rows))
      case .covers(let title, _): kept.append(.covers(title: title, rows))
      }
    }
    return kept
  }
}

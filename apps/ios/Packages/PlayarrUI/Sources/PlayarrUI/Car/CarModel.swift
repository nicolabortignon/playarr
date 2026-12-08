import PlayarrAPI
import PlayarrPlayer

/// How much a car lets a screen hold (`CPListTemplate.maximumItemCount`, `maximumSectionCount`,
/// `CPListImageRowItem.maximumImageCount`), read when the screens are built.
public struct CarLimits: Equatable, Sendable {
  /// Items across a whole template, all its sections together. `CarCatalog` counts each list row as one item and a
  /// whole row of covers as one (a `CPListImageRowItem`, as CarPlay counts it), however many covers it holds.
  public var items: Int
  /// Sections in a template.
  public var sections: Int
  /// Covers in one row of covers.
  public var coversPerRow: Int

  public init(items: Int, sections: Int, coversPerRow: Int) {
    self.items = items
    self.sections = sections
    self.coversPerRow = coversPerRow
  }
}

public enum CarArt: Hashable, Sendable {
  /// A cover or photo by its server path.
  case cover(String?)
  /// A mix's cover, drawn as Home draws it.
  case mix(MixSummary)
  /// An SF Symbol.
  case symbol(String)
}

/// A list a row opens.
public enum CarList: Hashable, Sendable {
  case favorites, playlists, artists, albums
  case artist(id: Int, name: String)
}

public enum CarAction: Hashable, Sendable {
  case play(QuickPlay.Choice)
  case open(CarList)
}

public struct CarRow: Hashable, Sendable, Identifiable {
  /// Stable, and unique within a template ("album:12", "heard:album:12", "mix:vibes", "download:album:3", "lucky"), so
  /// the car's templates can be updated in place.
  public var id: String
  public var title: String
  public var subtitle: String?
  public var art: CarArt?
  /// Nil for a row that only says something ("Can’t reach your server.").
  public var action: CarAction?

  public init(id: String, title: String, subtitle: String? = nil, art: CarArt? = nil, action: CarAction? = nil) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.art = art
    self.action = action
  }
}

public enum CarSection: Hashable, Sendable {
  case rows(header: String?, [CarRow])
  /// A row of covers under a title (`CPListImageRowItem`).
  case covers(title: String, [CarRow])

  /// The rows' header, or the covers' title.
  public var title: String? {
    switch self {
    case .rows(let header, _): header
    case .covers(let title, _): title
    }
  }

  /// The list rows, or the covers.
  public var rows: [CarRow] {
    switch self {
    case .rows(_, let rows), .covers(_, let rows): rows
    }
  }
}

public struct CarTab: Hashable, Sendable, Identifiable {
  public enum Kind: String, Sendable { case home, mixes, library, downloads }
  public var kind: Kind
  public var title: String
  /// An SF Symbol, the tab's image.
  public var symbol: String
  public var sections: [CarSection]
  public var id: Kind { kind }

  public init(kind: Kind, title: String, symbol: String, sections: [CarSection]) {
    self.kind = kind
    self.title = title
    self.symbol = symbol
    self.sections = sections
  }
}

public enum CarScreen: Equatable, Sendable {
  case notSignedIn
  case tabs([CarTab])
}

/// What the account has, for the car's tabs (`CarLibrary.shelves()`).
public struct CarShelves: Equatable, Sendable {
  /// The server answered; when not, only Downloads goes on.
  public var reachable: Bool
  /// The song queued, playing or paused.
  public var current: Track?
  public var playing: Bool
  /// Albums heard lately (Home's Jump back in).
  public var heardLately: [Album]
  /// Albums added lately, newest first.
  public var recentlyAdded: [Album]
  public var mixes: [MixSummary]
  public var downloads: [PinnedDownload]

  public init(
    reachable: Bool = true, current: Track? = nil, playing: Bool = false, heardLately: [Album] = [],
    recentlyAdded: [Album] = [], mixes: [MixSummary] = [], downloads: [PinnedDownload] = []
  ) {
    self.reachable = reachable
    self.current = current
    self.playing = playing
    self.heardLately = heardLately
    self.recentlyAdded = recentlyAdded
    self.mixes = mixes
    self.downloads = downloads
  }
}

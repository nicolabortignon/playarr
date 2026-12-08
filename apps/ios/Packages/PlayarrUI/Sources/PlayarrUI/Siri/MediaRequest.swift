import Foundation

/// What Siri heard, as plain values (the app maps `INMediaSearch` onto it).
public struct MediaRequest: Hashable, Sendable {
  public enum Kind: Hashable, Sendable { case unspecified, song, album, artist, playlist }

  public var kind: Kind
  public var name: String?
  public var artist: String?
  public var album: String?
  public var moods: [String]
  public var shuffle: Bool?
  /// "Play more like this".
  public var moreLikeThis: Bool

  public init(
    kind: Kind = .unspecified, name: String? = nil, artist: String? = nil, album: String? = nil, moods: [String] = [],
    shuffle: Bool? = nil, moreLikeThis: Bool = false
  ) {
    self.kind = kind
    self.name = Self.said(name)
    self.artist = Self.said(artist)
    self.album = Self.said(album)
    self.moods = moods.compactMap(Self.said)
    self.shuffle = shuffle
    self.moreLikeThis = moreLikeThis
  }

  var namesNothing: Bool { name == nil && artist == nil && album == nil && moods.isEmpty }

  /// Trimmed, and nil when nothing's left.
  private static func said(_ text: String?) -> String? {
    guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    return trimmed
  }
}

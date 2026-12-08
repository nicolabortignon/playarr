import CarPlay
import PlayarrAPI
import PlayarrUI
import UIKit

/// The car's pictures (plan 12): covers through the account's image cache at the size the car shows them, mix covers
/// drawn as Home draws them, SF Symbols. Each is kept for the connection, so a template rebuilt in place shows what was
/// loaded rather than a placeholder again.
@MainActor
final class CarArtwork {
  private struct Key: Hashable {
    let art: CarArt
    let points: CGFloat
  }

  /// The car screen's scale (`carTraitCollection.displayScale`), 2 when the car doesn't say.
  var scale: CGFloat
  private let theme: Theme
  private var loaded: [Key: UIImage] = [:]
  /// Loaded pictures kept at most; past it the oldest go first.
  private static let kept = 300
  private var order: [Key] = []
  private var tiles: [CGFloat: UIImage] = [:]
  /// Bumped by `forget()`: a picture asked for before it is never kept or handed back after.
  private var generation = 0

  init(scale: CGFloat, theme: Theme) {
    self.scale = scale > 0 ? scale : 2
    self.theme = theme
  }

  /// What a row shows straight away: its symbol, a picture loaded before, or a plain tile until it comes.
  func placeholder(_ art: CarArt?, points: CGFloat) -> UIImage? {
    guard let art else { return nil }
    if case .symbol(let name) = art { return UIImage(systemName: name) }
    return loaded[Key(art: art, points: points)] ?? tile(points: points)
  }

  /// Whether `art` has a picture still to load (a cover or a mix not loaded yet).
  func needsLoading(_ art: CarArt?, points: CGFloat) -> Bool {
    switch art {
    case .cover(let path?): loaded[Key(art: .cover(path), points: points)] == nil
    case .mix(let mix): loaded[Key(art: .mix(mix), points: points)] == nil
    case .cover(nil), .symbol, nil: false
    }
  }

  /// The picture for `art`, `points` wide; nil for a symbol, a cover without a path, one that can't be had, or one
  /// asked for before `forget()` (another account's).
  func image(_ art: CarArt, points: CGFloat, session: AccountSession) async -> UIImage? {
    let key = Key(art: art, points: points)
    if let image = loaded[key] { return image }
    let asked = generation
    let image: UIImage?
    switch art {
    case .cover(let path?):
      let data = await session.images.data(path, size: ImageCache.pixels(points: points, scale: scale))
      image = await data.flatMap { UIImage(data: $0, scale: scale) }?.byPreparingForDisplay()
    case .mix(let mix):
      image = await MixCoverPicture.draw(mix, session: session, theme: theme, points: points, scale: scale)
        .map { UIImage(cgImage: $0, scale: scale, orientation: .up) }
    case .cover(nil), .symbol:
      image = nil
    }
    guard asked == generation else { return nil }
    if let image { keep(image, as: key) }
    return image
  }

  /// Forgets every picture: another account's covers aren't this one's.
  func forget() {
    generation += 1
    loaded = [:]
    order = []
  }

  private func keep(_ image: UIImage, as key: Key) {
    if loaded.updateValue(image, forKey: key) == nil { order.append(key) }
    while order.count > Self.kept { loaded[order.removeFirst()] = nil }
  }

  /// A plain square, where a cover goes until it loads.
  private func tile(points: CGFloat) -> UIImage {
    if let tile = tiles[points] { return tile }
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    let tile = UIGraphicsImageRenderer(size: CGSize(width: points, height: points), format: format).image { context in
      UIColor.secondarySystemFill.setFill()
      context.fill(CGRect(x: 0, y: 0, width: points, height: points))
    }
    tiles[points] = tile
    return tile
  }
}

import PlayarrAPI
import SwiftUI

/// A mix's cover as a picture, for where a view can't go (a widget's snapshot, a CarPlay row): Home's `MixCover`
/// without its title, with its album covers handed over loaded, as a picture drawn once can't wait for them. The wash
/// Vibes, Discovery and On Repeat take from their covers' colors comes out as the mix's own color.
@MainActor
public enum MixCoverPicture {
  /// `mix`'s cover `points` wide at `scale`, its album covers from the account's image cache; nil if it can't be drawn.
  public static func draw(_ mix: MixSummary, session: AccountSession, theme: Theme, points: CGFloat, scale: CGFloat) async -> CGImage? {
    let size = ImageCache.pixels(points: points, scale: scale)
    var presets: [String: Image] = [:]
    for path in mix.covers.prefix(4) {
      if let data = await session.images.data(path, size: size), let picture = CGImage.decoded(data) {
        presets[path] = Image(decorative: picture, scale: 1)
      }
    }
    let renderer = ImageRenderer(
      content: MixCover(mix: mix, width: points, titled: false)
        .environment(theme)
        .environment(session)
        .environment(\.presetCovers, presets))
    renderer.scale = scale
    return renderer.cgImage
  }
}

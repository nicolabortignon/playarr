import Foundation
import ImageIO
import PlayarrAPI
import UniformTypeIdentifiers

extension WidgetPublisher.Art {
  /// How wide a cover is drawn on a widget, in points, at most: a large widget's tile.
  static let points: CGFloat = 128

  /// The account's: album covers from its image cache, mix covers drawn by Home's `MixCover` (`MixCoverPicture`).
  public static func live(session: AccountSession, theme: Theme) -> Self {
    let size = ImageCache.pixels(points: points, scale: 2)
    return Self(
      albumCover: { path in await session.images.data(path, size: size) },
      mixCover: { mix in await MixCoverPicture.draw(mix, session: session, theme: theme, points: points, scale: 2)?.jpegData })
  }
}

extension CGImage {
  static func decoded(_ data: Data) -> CGImage? {
    CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
  }

  /// As a JPEG, for a widget's cover.
  var jpegData: Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, self, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
  }
}

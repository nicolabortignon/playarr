// Writes a copy of a PNG without transparency, in the same colours: App Store Connect refuses screenshots
// with an alpha channel, and XCUITest's screenshots have one. Run by scripts/screenshots.mjs:
//   swift scripts/flatten-png.swift in.png out.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard (args.count == 3 || (args.count == 4 && args[3] == "--landscape-left")),
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)
else {
  FileHandle.standardError.write(Data("usage: swift flatten-png.swift in.png out.png [--landscape-left] (in.png must be an image)\n".utf8))
  exit(1)
}
// XCUIScreen can return portrait pixels even for an iPad held landscape left. Rotate only those exports.
let rotate = args.count == 4 && image.height > image.width
guard let context = CGContext(data: nil, width: rotate ? image.height : image.width, height: rotate ? image.width : image.height,
                              bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { exit(1) }
if rotate {
  context.translateBy(x: CGFloat(image.height), y: 0)
  context.rotate(by: .pi / 2)
}
let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
context.setFillColor(CGColor(gray: 0, alpha: 1))
context.fill(all)
context.draw(image, in: all)
guard let flat = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(destination, flat, nil)
exit(CGImageDestinationFinalize(destination) ? 0 : 1)

// `noren wallpaper make OUT.heic HH:MM=IMAGE...`: a dynamic wallpaper that changes with the time of
// day, for `[displays] wallpaper` or System Settings. ImageIO writes the images into one HEIC
// file, the first carrying the schedule (NorenCore/DynamicWallpaper) as the XMP tag
// apple_desktop:h24, in the namespace macOS's own dynamic wallpapers use, and the frames for Light
// and Dark appearance as apple_desktop:apr, which macOS 14 and later show when the wallpaper
// follows the appearance (WallpaperSchedule).
import Foundation
import ImageIO
import NorenCore
import UniformTypeIdentifiers

enum WallpaperCommand {
  static let usage = "usage: noren wallpaper make OUT.heic HH:MM=IMAGE..."
  /// The HEIC quality of each image, for the stills of WallpaperStills too
  static let quality = 0.9

  static func run(_ arguments: [String]) -> Int32 {
    guard arguments.count >= 3, arguments[0] == "make" else {
      return Commands.fail(usage, status: 2)
    }
    let out = URL(fileURLWithPath: arguments[1])
    let wallpaper: DynamicWallpaper
    do {
      wallpaper = try DynamicWallpaper(arguments: Array(arguments.dropFirst(2)))
    } catch {
      return Commands.fail("wallpaper: \(error)\n\(usage)", status: 2)
    }

    var images: [CGImage] = []
    for path in wallpaper.images {
      guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
      else { return Commands.fail("wallpaper: cannot read \(path) as an image") }
      if let first = images.first, first.width != image.width || first.height != image.height {
        return Commands.fail(
          "wallpaper: \(path) is \(image.width)x\(image.height), not \(first.width)x\(first.height)"
            + " as \(wallpaper.images[0]) is")
      }
      images.append(image)
    }

    let namespace = "http://ns.apple.com/namespace/1.0/" as CFString
    let metadata = CGImageMetadataCreateMutable()
    guard
      CGImageMetadataRegisterNamespaceForPrefix(
        metadata, namespace, "apple_desktop" as CFString, nil),
      [("h24", wallpaper.schedule.h24), ("apr", wallpaper.schedule.apr)].allSatisfy({
        name, value in
        guard
          let tag = CGImageMetadataTagCreate(
            namespace, "apple_desktop" as CFString, name as CFString, .string, value as CFString)
        else { return false }
        return CGImageMetadataSetTagWithPath(
          metadata, nil, "apple_desktop:\(name)" as CFString, tag)
      }),
      let destination = CGImageDestinationCreateWithURL(
        out as CFURL, UTType.heic.identifier as CFString, images.count, nil)
    else { return Commands.fail("wallpaper: cannot write \(out.path)") }
    let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
    CGImageDestinationAddImageAndMetadata(destination, images[0], metadata, options)
    for image in images.dropFirst() {
      CGImageDestinationAddImage(destination, image, options)
    }
    guard CGImageDestinationFinalize(destination) else {
      return Commands.fail("wallpaper: cannot write \(out.path)")
    }
    print("\(out.path): \(images.count) images, \(wallpaper.schedule.changes.count) changes a day")
    return 0
  }
}

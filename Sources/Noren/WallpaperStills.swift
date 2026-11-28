// A wallpaper that changes with the time of day, its frames as still images of their own, for the
// displays part to set one at a time. macOS shows such a wallpaper by the time only when System
// Settings' menu for it says Dynamic, which nothing public can choose (WallpaperSchedule).
//
// The stills go in ~/Library/Caches/noren/wallpaper, in a folder named for the wallpaper's path,
// size and modification date: a changed file gets new paths, which macOS draws afresh, where it
// would keep showing an old image at an unchanged path. Only the current wallpaper's folder is
// kept. Each still is written when first shown, at the quality `noren wallpaper make` writes.
import CryptoKit
import Foundation
import ImageIO
import NorenCore
import UniformTypeIdentifiers

struct WallpaperStills {
  /// A still that could not be written.
  struct WriteError: Error, CustomStringConvertible {
    let description: String
  }

  private static let root = URL.cachesDirectory.appending(path: "noren/wallpaper")

  let schedule: WallpaperSchedule
  private let source: CGImageSource
  private let folder: URL

  /// The stills of the wallpaper at `url`, or nil when it does not change with the time of day.
  init?(of url: URL) {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
      let modified = attributes[.modificationDate] as? Date,
      let size = attributes[.size] as? Int,
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let schedule = WallpaperSchedule(source: source)
    else { return nil }
    self.schedule = schedule
    self.source = source
    let key = Data("\(url.path)\n\(size)\n\(modified.timeIntervalSince1970)".utf8)
    folder = Self.root.appending(
      path: SHA256.hash(data: key).prefix(8).map { String(format: "%02x", $0) }.joined())
  }

  /// The still of `frame`, written first when it is not there yet.
  func still(_ frame: Int) throws -> URL {
    let still = folder.appending(path: "\(frame).heic")
    let files = FileManager.default
    if files.fileExists(atPath: still.path) { return still }
    if !files.fileExists(atPath: folder.path) {
      for old in (try? files.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil))
        ?? []
      {
        try? files.removeItem(at: old)
      }
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    // Written beside it and moved into place, so a still cut short is never shown
    let partial = folder.appending(path: "\(frame).partial.heic")
    guard
      let destination = CGImageDestinationCreateWithURL(
        partial as CFURL, UTType.heic.identifier as CFString, 1, nil)
    else { throw WriteError(description: "cannot write \(partial.path)") }
    CGImageDestinationAddImageFromSource(
      destination, source, frame,
      [kCGImageDestinationLossyCompressionQuality: WallpaperCommand.quality] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      try? files.removeItem(at: partial)
      throw WriteError(description: "cannot write frame \(frame) to \(partial.path)")
    }
    try files.moveItem(at: partial, to: still)
    return still
  }
}

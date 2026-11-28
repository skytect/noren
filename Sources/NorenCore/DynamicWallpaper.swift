// What `noren wallpaper make` builds: a dynamic wallpaper's images, in the order they go in the HEIC
// file, and its schedule (WallpaperSchedule), from arguments `HH:MM=IMAGE`. An image named at two
// times, a night that comes back after midnight say, is stored once.

/// A dynamic wallpaper's images and when each shows.
public struct DynamicWallpaper: Equatable, Sendable {
  /// An argument that is not `HH:MM=IMAGE`, or a time given twice.
  public struct ArgumentError: Error, Equatable, CustomStringConvertible {
    public let description: String
  }

  /// The image files, each once, in the order they first show in the day
  public let images: [String]
  public let schedule: WallpaperSchedule

  /// The wallpaper `arguments` describe, each `HH:MM=IMAGE`: IMAGE shows from HH:MM until the next
  /// time, the last until the first time the next day.
  public init(arguments: [String]) throws(ArgumentError) {
    var shows: [(start: Double, image: String)] = []
    for argument in arguments {
      let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
      let clock = parts.first?.split(separator: ":", omittingEmptySubsequences: false) ?? []
      guard parts.count == 2, clock.count == 2, let hour = Int(clock[0]),
        let minute = Int(clock[1]), (0..<24).contains(hour), (0..<60).contains(minute)
      else { throw ArgumentError(description: "not HH:MM=IMAGE: \(argument)") }
      let start = Double(hour * 60 + minute) / 1440
      guard !shows.contains(where: { $0.start == start }) else {
        throw ArgumentError(description: "two images at \(parts[0])")
      }
      shows.append((start, parts[1]))
    }
    shows.sort { $0.start < $1.start }
    var images: [String] = []
    for show in shows where !images.contains(show.image) {
      images.append(show.image)
    }
    guard
      let schedule = WallpaperSchedule(
        changes: shows.map { show in
          .init(start: show.start, frame: images.firstIndex(of: show.image)!)
        })
    else { throw ArgumentError(description: "no images") }
    self.images = images
    self.schedule = schedule
  }
}

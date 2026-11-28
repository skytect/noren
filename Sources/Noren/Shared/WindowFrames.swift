// Windows' frames as the window server has them now, by window id, for the ones on screen.
// CGWindowListCreateDescriptionFromArray takes the ids themselves as the array's values, not
// numbers. After AeroSpace is asked to resize, each app takes the new frame in its own time:
// settled(_:) waits for the frames to hold still.
import CoreGraphics
import Foundation

nonisolated enum WindowFrames {
  /// How often, and how long at most, settled(_:) looks
  private static let settleLook: TimeInterval = 0.015
  private static let settleLimit: TimeInterval = 0.2

  static func of(_ windows: [CGWindowID]) -> [CGWindowID: CGRect] {
    let infos = descriptions(windows)
    var frames: [CGWindowID: CGRect] = [:]
    for info in infos {
      guard info[kCGWindowIsOnscreen as String] as? Bool == true,
        let id = info[kCGWindowNumber as String] as? CGWindowID,
        let bounds = info[kCGWindowBounds as String] as? NSDictionary,
        let frame = CGRect(dictionaryRepresentation: bounds)
      else { continue }
      frames[id] = frame
    }
    return frames
  }

  /// The screens' frames, in the same coordinates
  static func screens() -> [CGRect] {
    var displays = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(16, &displays, &count) == .success else { return [] }
    return displays.prefix(Int(count)).map(CGDisplayBounds)
  }

  /// The ones of `windows` that still exist, on screen or not
  static func existing(_ windows: [CGWindowID]) -> Set<CGWindowID> {
    Set(descriptions(windows).compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
  }

  private static func descriptions(_ windows: [CGWindowID]) -> [[String: Any]] {
    guard !windows.isEmpty else { return [] }
    var ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
    guard let array = CFArrayCreate(nil, &ids, ids.count, nil) else { return [] }
    return CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] ?? []
  }

  /// The frames of `windows` once two looks in a row agree, or as they are after settleLimit.
  /// Blocks while it waits: callers keep it off the main thread.
  static func settled(_ windows: [CGWindowID]) -> [CGWindowID: CGRect] {
    let deadline = Date(timeIntervalSinceNow: settleLimit)
    // The first look comes after a moment: AeroSpace has only just asked the apps
    Thread.sleep(forTimeInterval: settleLook)
    var frames = of(windows)
    while Date() < deadline {
      Thread.sleep(forTimeInterval: settleLook)
      let again = of(windows)
      if again == frames { break }
      frames = again
    }
    return frames
  }
}

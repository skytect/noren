// Windows' frames as the window server has them now, by window id, for the ones on screen.
// CGWindowListCreateDescriptionFromArray takes the ids themselves as the array's values, not
// numbers.
import CoreGraphics
import Foundation

enum WindowFrames {
  static func of(_ windows: [CGWindowID]) -> [CGWindowID: CGRect] {
    guard !windows.isEmpty else { return [:] }
    var ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
    guard let array = CFArrayCreate(nil, &ids, ids.count, nil),
      let infos = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]]
    else { return [:] }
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
}

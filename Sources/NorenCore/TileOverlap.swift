// Tiled windows overlapping. AeroSpace gives a window the size its tile has, but an app may keep a
// window wider or taller than that, at the least it allows; then the window spills over its
// neighbour. A resize that makes windows overlap more than before went past an app's least size,
// and is taken back (Resize, GapResize).
import CoreGraphics

public enum TileOverlap {
  /// The area, in square points, by which the windows at `frames` cover one another, counting each
  /// pair once; a sliver a point wide does not count, as frames may be a point off
  public static func area(_ frames: [CGRect]) -> CGFloat {
    var total: CGFloat = 0
    for (index, frame) in frames.enumerated() {
      for other in frames[(index + 1)...] {
        let shared = frame.intersection(other)
        guard !shared.isNull, shared.width > 1, shared.height > 1 else { continue }
        total += shared.width * shared.height
      }
    }
    return total
  }

  /// Whether the windows at `after` overlap more than they did at `before`: a resize between the two
  /// went past an app's least size
  public static func grew(from before: [CGRect], to after: [CGRect]) -> Bool {
    area(after) > area(before)
  }
}

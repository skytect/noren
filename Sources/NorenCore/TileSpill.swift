// Tiled windows spilling. AeroSpace gives a window the size of its tile, but an app may keep a
// window wider or taller than that, at the least it allows: the window then spills over its
// neighbour, or past the screen's edge when it has none that way. A resize that leaves windows
// spilling further went past an app's least size; it is taken back by as much as they spill, so
// the edge stops right at that size (Resize, GapResize).
import CoreGraphics

public enum TileSpill {
  public enum Axis: Sendable {
    case width, height
  }

  /// How far, in points along `axis`, the windows at `frames` spill the most: over one another,
  /// or past the edges of the screen (of `screens`) holding most of the window. A point does not
  /// count, as frames may be a point off.
  public static func extent(_ frames: [CGRect], screens: [CGRect], along axis: Axis) -> CGFloat {
    var most: CGFloat = 0
    for (index, frame) in frames.enumerated() {
      for other in frames[(index + 1)...] {
        let shared = frame.intersection(other)
        guard !shared.isNull, shared.width > 1, shared.height > 1 else { continue }
        most = max(most, axis == .width ? shared.width : shared.height)
      }
      guard let screen = home(of: frame, among: screens) else { continue }
      let past =
        axis == .width
        ? max(frame.maxX - screen.maxX, screen.minX - frame.minX)
        : max(frame.maxY - screen.maxY, screen.minY - frame.minY)
      if past > 1 { most = max(most, past) }
    }
    return most
  }

  /// How far a resize from `before` to `after` went past an app's least size along `axis`: by how
  /// much more the windows spill, in whole points; 0 when they spill no further.
  public static func overshoot(
    from before: [CGRect], to after: [CGRect], screens: [CGRect], along axis: Axis
  ) -> Int {
    let grown =
      extent(after, screens: screens, along: axis) - extent(before, screens: screens, along: axis)
    return grown > 1 ? Int(grown.rounded(.up)) : 0
  }

  private static func home(of frame: CGRect, among screens: [CGRect]) -> CGRect? {
    screens.max {
      area(frame.intersection($0)) < area(frame.intersection($1))
    }.flatMap { area(frame.intersection($0)) > 0 ? $0 : nil }
  }

  private static func area(_ rect: CGRect) -> CGFloat {
    rect.isNull ? 0 : rect.width * rect.height
  }
}

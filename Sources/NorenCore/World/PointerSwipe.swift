// The pointer dragged with the drag modifier and the middle button, niri's spatial movement grab
// (niri 0e0d706c src/input/spatial_movement_grab.rs): once it has gone 8 points from where it was
// pressed (GTK's threshold, as niri's), sideways moves the view and up and down switches
// workspaces, the content following the pointer, then glides on from the release as a swipe does.
// It goes out as the trackpad's gestures, in niri's touchpad units, which the Layout scales back:
// a point of pointer travel is a point of view travel (niri passes a mouse's distance unscaled,
// scrolling.rs:3182-3186), and a display's height with its gap is one workspace
// (monitor.rs:1929-1933).

import CoreGraphics

public struct PointerSwipe: Equatable, Sendable {
  /// How far the pointer goes before the drag takes its direction, in points
  public static let threshold = 8.0

  private enum Phase: Equatable, Sendable {
    case recognizing
    case view
    case workspaces
  }

  private let start: CGPoint
  private var last: CGPoint
  private var phase = Phase.recognizing
  /// Touchpad units per point of pointer travel, sideways and up and down
  private let unitsAcross: Double
  private let unitsUp: Double

  /// A drag pressed at `point` on `display`.
  public init(at point: CGPoint, on display: Display) {
    start = point
    last = point
    unitsAcross = Workspace.viewGestureTravel / max(display.spec.workArea.width, 1)
    unitsUp = Display.workspaceGestureTravel / max(display.workspaceStride, 1)
  }

  /// The gestures the pointer moving to `point` (global) at `time` makes.
  public mutating func follow(to point: CGPoint, time: Double) -> [Gesture] {
    defer { last = point }
    switch phase {
    case .recognizing:
      let dx = point.x - start.x
      let dy = point.y - start.y
      guard dx * dx + dy * dy >= Self.threshold * Self.threshold else { return [] }
      if abs(dx) > abs(dy) {
        phase = .view
        return [.viewBegan(at: start), .viewMoved(delta: -dx * unitsAcross, time: time)]
      }
      phase = .workspaces
      return [.workspaceBegan(at: start), .workspaceMoved(delta: -dy * unitsUp, time: time)]
    case .view:
      return [.viewMoved(delta: -(point.x - last.x) * unitsAcross, time: time)]
    case .workspaces:
      return [.workspaceMoved(delta: -(point.y - last.y) * unitsUp, time: time)]
    }
  }

  /// The gestures letting go makes.
  public func end() -> [Gesture] {
    switch phase {
    case .recognizing: []
    case .view: [.viewEnded]
    case .workspaces: [.workspaceEnded]
    }
  }
}

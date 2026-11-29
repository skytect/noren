// Scrolling in the overview, as niri's (input/mod.rs:3790-3870 and 3626-3760): two fingers on a
// trackpad move the workspaces up and down, or the view of the workspace under the pointer
// sideways, whichever way they first go, following the fingers like the three-finger swipes do
// outside it; a mouse wheel steps the workspaces under the pointer one a notch. Deltas come as AppKit reports them, in
// points, already turned for natural scrolling, so content follows the fingers as the person has
// set it to.

import CoreGraphics

/// One scroll event, as AppKit reports it.
public struct ScrollEvent: Equatable, Sendable {
  /// Where the pointer is, global
  public var point: CGPoint
  /// AppKit's `scrollingDeltaX` and `scrollingDeltaY`: positive moving content right and down
  public var dx: Double
  public var dy: Double
  /// A trackpad's (or a smooth mouse's) points rather than a wheel's lines
  public var isPrecise: Bool
  public var phase: Phase
  public var time: Double

  public enum Phase: Equatable, Sendable {
    /// The fingers touched, are moving, or lifted
    case began, changed, ended
    /// Coasting after the fingers lifted, or a wheel, which has no phases
    case none
  }

  public init(
    point: CGPoint, dx: Double, dy: Double, isPrecise: Bool, phase: Phase, time: Double
  ) {
    self.point = point
    self.dx = dx
    self.dy = dy
    self.isPrecise = isPrecise
    self.phase = phase
    self.time = time
  }
}

/// Scroll events in the overview to the World's gestures and commands.
public struct OverviewScroll: Equatable, Sendable {
  private enum Axis: Equatable, Sendable {
    case view, workspaces
  }

  /// The fingers' axis once they have moved, nil before
  private var axis: Axis?
  private var touching = false

  public init() {}

  /// The events `event` makes, in order. Coasting after the fingers lift is left out: the
  /// Layout coasts on the fingers' speed itself.
  public mutating func follow(_ event: ScrollEvent) -> [Event] {
    guard event.isPrecise else {
      guard event.dy != 0 else { return [] }
      return [.command(.layout(.stepWorkspace(by: event.dy > 0 ? -1 : 1, at: event.point)))]
    }
    let gestures: [Gesture]
    switch event.phase {
    case .began:
      let ended = end()
      touching = true
      gestures = ended + moved(event)
    case .changed:
      gestures = touching ? moved(event) : []
    case .ended:
      gestures = end()
    case .none:
      gestures = []
    }
    return gestures.map { .gesture($0) }
  }

  /// The overview closed: a scroll under way is over.
  public mutating func reset() -> [Event] {
    end().map { .gesture($0) }
  }

  private mutating func moved(_ event: ScrollEvent) -> [Gesture] {
    guard event.dx != 0 || event.dy != 0 else { return [] }
    switch axis {
    case .view: return [.viewMoved(delta: -event.dx, time: event.time)]
    case .workspaces: return [.workspaceMoved(delta: -event.dy, time: event.time)]
    case nil:
      if abs(event.dy) >= abs(event.dx) {
        axis = .workspaces
        return [
          .workspaceBegan(at: event.point), .workspaceMoved(delta: -event.dy, time: event.time),
        ]
      }
      axis = .view
      return [.viewBegan(at: event.point), .viewMoved(delta: -event.dx, time: event.time)]
    }
  }

  private mutating func end() -> [Gesture] {
    defer {
      axis = nil
      touching = false
    }
    switch axis {
    case .view: return [.viewEnded]
    case .workspaces: return [.workspaceEnded]
    case nil: return []
    }
  }
}

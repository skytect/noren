// The overview's progress, after niri's `OverviewProgress` (niri 0e0d706c src/layout/mod.rs:552-565,
// 3895-3962 and 4758-4791): 0 closed, 1 open, and in between while it opens or closes. Keys and
// `noren overview` spring it open or shut; four fingers on the trackpad move it with them and, on
// lift, it springs to whichever end it would have coasted nearer, at the fingers' speed. Windows
// are seen zoomed by `overviewZoom(at:)`; nothing laid out changes, so opening and closing move
// no window, only how it is seen (World/Commit.swift).
//
// Points the person points at in the overview are where windows are seen, not laid out:
// `laidOut(_:at:)` turns one into the other through the zoom of the display under it.

import CoreGraphics

/// How far open the overview is, moving or not.
enum OverviewMotion: Equatable, Sendable {
  /// At rest: open or closed as `Layout.overviewOpen` says
  case still
  case moving(Spring)
  case tracking(OverviewGesture)
}

/// Fingers opening or closing the overview (niri `OverviewGesture`, mod.rs:559-565).
struct OverviewGesture: Equatable, Sendable {
  var tracker = SwipeTracker()
  /// The progress when the fingers landed
  var start: Double
  var current: Double
}

extension Layout {
  /// Touchpad travel that opens or closes the overview all the way (niri
  /// `OVERVIEW_GESTURE_MOVEMENT`, mod.rs:102-103).
  public static let overviewGestureTravel = 300.0

  /// How far open the overview is at `time`: 0 closed, 1 open, a little past either end while
  /// fingers pull it there.
  public func overviewProgress(at time: Double) -> Double {
    switch overviewMotion {
    case .still: overviewOpen ? 1 : 0
    case .moving(let spring): spring.value(at: time)
    case .tracking(let gesture): gesture.current
    }
  }

  /// How much smaller windows are seen at `time`: 1 closed, `OverviewZoom.openZoom` open (niri
  /// `compute_overview_zoom`, mod.rs:5162-5171). Never larger than they are: the Dock only scales
  /// windows down.
  public func overviewZoom(at time: Double) -> Double {
    1 - max(overviewProgress(at: time), 0) * (1 - OverviewZoom.openZoom)
  }

  /// `display`'s overview geometry at `time`.
  public func overview(of display: Display, at time: Double) -> OverviewZoom {
    OverviewZoom(display, zoom: overviewZoom(at: time), at: time)
  }

  /// The front window seen under `point` (global) at `time`, through the overview's zoom.
  public func window(seenAt point: CGPoint, at time: Double) -> WindowID? {
    let d = display(at: point)
    let zoom = overview(of: displays[d], at: time)
    // Later placements are drawn over earlier ones: floating windows over tiles
    let seen = placements(at: time).reversed().filter { $0.display == displays[d].id }
      .map { (window: $0.window, frame: zoom.presented($0.frame)) }
    return OverviewZoom.window(at: point, in: seen)
  }

  /// The workspace seen under `point` (global) at `time`, nil where there is none.
  public func workspace(seenAt point: CGPoint, at time: Double) -> WorkspaceID? {
    workspaceIndex(seenAt: point, at: time).map { displays[$0.display].workspaces[$0.workspace].id }
  }

  /// The display under `point` (global, as seen; the focused one when none is) and where `point`
  /// is laid out on it.
  func laidOut(_ point: CGPoint, at time: Double) -> (display: Int, point: CGPoint) {
    let d = display(at: point)
    return (d, overview(of: displays[d], at: time).laidOut(point))
  }

  /// The display and workspace whose band holds `point` (global, as seen) at `time`.
  func workspaceIndex(seenAt point: CGPoint, at time: Double) -> (display: Int, workspace: Int)? {
    guard let d = displays.firstIndex(where: { $0.spec.frame.contains(point) }),
      let w = overview(of: displays[d], at: time).workspace(at: point)
    else { return nil }
    return (d, w)
  }

  /// Where workspace `w` of display `d` is laid out at `time`: its top-left corner, global.
  func workspaceOrigin(_ d: Int, _ w: Int, at time: Double) -> CGPoint {
    let display = displays[d]
    let y = (Double(w) - display.renderIndex(at: time)) * display.workspaceStride
    return CGPoint(x: display.spec.frame.minX, y: display.spec.frame.minY + y)
  }

  // MARK: Opening and closing

  /// Opens or closes the overview on a spring, from where it is at the speed it goes.
  mutating func toggleOverview(now: Double) {
    let from = overviewProgress(at: now)
    let velocity: Double
    if case .moving(let spring) = overviewMotion {
      velocity = spring.velocity(at: now)
    } else {
      velocity = 0
    }
    overviewOpen.toggle()
    overviewMotion = .moving(
      Spring(
        from: from, to: overviewOpen ? 1 : 0, velocity: velocity, at: now,
        parameters: options.motion, precision: 0.001))
  }

  /// Fingers land: the overview follows them from where it is, and counts as open meanwhile.
  mutating func beginOverviewGesture(now: Double) {
    let current = overviewProgress(at: now)
    overviewOpen = true
    overviewMotion = .tracking(OverviewGesture(start: current, current: current))
  }

  /// Follows the fingers: `delta` in touchpad travel, positive opening.
  public mutating func trackOverview(delta: Double, at time: Double) {
    guard case .tracking(var gesture) = overviewMotion else { return }
    gesture.tracker.push(delta, at: time)
    gesture.current = RubberBand.overview.clamp(
      gesture.start + gesture.tracker.position / Self.overviewGestureTravel, lower: 0, upper: 1)
    overviewMotion = .tracking(gesture)
  }

  /// Lets go: open or closed, whichever it would have coasted nearer, on a spring at the fingers'
  /// speed.
  mutating func endOverviewGesture(now: Double) {
    guard case .tracking(var gesture) = overviewMotion else { return }
    gesture.tracker.push(0, at: now)
    let travel = Self.overviewGestureTravel
    let position = gesture.start + gesture.tracker.position / travel
    let landing = min(max(gesture.start + gesture.tracker.projectedEnd / travel, 0), 1).rounded()
    let velocity =
      gesture.tracker.velocity / travel
      * RubberBand.overview.clampDerivative(position, lower: 0, upper: 1)
    overviewOpen = landing == 1
    overviewMotion = .moving(
      Spring(
        from: gesture.current, to: landing, velocity: velocity, at: now,
        parameters: options.motion, precision: 0.001))
  }

  func isOverviewSettled(at time: Double) -> Bool {
    switch overviewMotion {
    case .still: true
    case .moving(let spring): spring.isSettled(at: time)
    case .tracking: false
    }
  }

  mutating func settleOverview(at time: Double) {
    if case .moving(let spring) = overviewMotion, spring.isSettled(at: time) {
      overviewMotion = .still
    }
  }
}

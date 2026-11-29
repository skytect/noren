// niri's overview (monitor.rs:1371-1386 and 1488-1517): each display's whole stack of workspaces,
// zoomed out about the display's centre, live. The windows are the real ones, scaled by the Dock
// through their transforms, so they keep drawing and nothing is captured; a window on a workspace
// out of view shows while its zoomed frame is on its display. The zoom follows the overview's
// progress (Layout/Overview.swift), 1 closed to `openZoom` open, so opening and closing animate.
//
// Coordinates are the window server's: global points, top-left, y down.
import CoreGraphics

/// The overview's geometry on one display at one zoom.
public struct OverviewZoom: Equatable, Sendable {
  /// How much smaller everything is shown with the overview open (niri's default `zoom`)
  public static let openZoom = 0.5

  /// The display's frame
  public let display: CGRect
  /// The distance from one workspace's top to the next one's, before zooming
  public let stride: Double
  /// The workspace laid out at the display's top before zooming, fractional mid-switch, and how
  /// many there are
  public let top: Double
  public let count: Int
  /// How much smaller everything is seen: 1 not at all
  public let zoom: Double

  public init(display: CGRect, stride: Double, top: Double, count: Int, zoom: Double) {
    self.display = display
    self.stride = stride
    self.top = top
    self.count = count
    self.zoom = zoom
  }

  /// Where a window laid out at `frame` (the stack where it is) is seen in the overview.
  public func presented(_ frame: CGRect) -> CGRect {
    CGRect(
      x: display.midX + (frame.minX - display.midX) * zoom,
      y: display.midY + (frame.minY - display.midY) * zoom,
      width: frame.width * zoom, height: frame.height * zoom)
  }

  /// Where a point seen at `point` is laid out: `presented` undone.
  public func laidOut(_ point: CGPoint) -> CGPoint {
    CGPoint(
      x: display.midX + (point.x - display.midX) / zoom,
      y: display.midY + (point.y - display.midY) / zoom)
  }

  /// Whether a window presented at `presented` shows: some of it is on its display.
  public func shows(_ presented: CGRect) -> Bool {
    presented.intersects(display)
  }

  /// The index of the workspace whose zoomed band holds `point`, nil off the display or past the
  /// stack's ends. The gap below a workspace counts as its own.
  public func workspace(at point: CGPoint) -> Int? {
    guard display.contains(point) else { return nil }
    let index = Int((top + (laidOut(point).y - display.minY) / stride).rounded(.down))
    return (0..<count).contains(index) ? index : nil
  }

  /// The window under `point` of `presented` frames listed front to back, nil for none.
  public static func window(
    at point: CGPoint, in presented: [(window: WindowID, frame: CGRect)]
  ) -> WindowID? {
    presented.first { $0.frame.contains(point) }?.window
  }
}

extension OverviewZoom {
  /// `display`'s overview at `now` and `zoom`, its stack where it is then
  public init(_ display: Display, zoom: Double, at now: Double) {
    self.init(
      display: display.spec.frame, stride: display.workspaceStride,
      top: display.renderIndex(at: now), count: display.workspaces.count, zoom: zoom)
  }
}

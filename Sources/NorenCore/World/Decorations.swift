// What noren draws beside the windows, as niri draws it in its layout: the focus ring around each
// workspace's active window (niri src/layout/tile.rs:530-556, focus_ring.rs), the tab indicator
// left of a tabbed column (tab_indicator.rs) and the insert hint where a dragged window would land
// (insert_hint_element.rs, monitor.rs:1121-1200). Each display frame they are worked out from the
// same shown frames as the windows, and the Dock draws them in the same window-server transaction
// as it moves the windows (Dock/decoration.m), so they move with their window in the same frame,
// through every glide, workspace switch, resize and zoom.
import CoreGraphics

/// A colour with alpha, each component from 0 to 1, in sRGB.
public struct RGBA: Equatable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  /// This colour with its alpha multiplied by `factor`, as niri's `Color * f32`
  /// (niri-config/src/appearance.rs:65-72).
  public func faded(_ factor: Double) -> RGBA {
    RGBA(red: red, green: green, blue: blue, alpha: alpha * factor)
  }
}

/// How the decorations look: noren.toml's `[border]`, its colours resolved.
public struct DecorationStyle: Equatable, Sendable {
  /// The focus ring's width, in points
  public var width: Double
  /// The focused window's ring runs from `start` at its top-left to `end` at its bottom-right
  public var start: RGBA
  public var end: RGBA
  /// The ring of a workspace's active window that has no keyboard focus, and the tab indicator's
  /// other tabs: niri's default `inactive-color` (niri-config/src/appearance.rs:249)
  public static let inactive = RGBA(red: 80 / 255, green: 80 / 255, blue: 80 / 255)

  public init(width: Double, start: RGBA, end: RGBA) {
    self.width = width
    self.start = start
    self.end = end
  }
}

/// One shape the Dock draws, a rounded rectangle filled or ringed with a gradient.
public struct Decoration: Equatable, Sendable {
  public enum Shape: Equatable, Sendable {
    /// A ring this wide, inside the frame
    case ring(width: Double)
    case filled
  }

  /// Where it is drawn, in global window-server coordinates
  public var frame: CGRect
  /// Its outer corners
  public var corners: WindowCorners
  public var shape: Shape
  /// The colours run from `start` at `gradient`'s top-left corner to `end` at its bottom-right
  public var start: RGBA
  public var end: RGBA
  public var gradient: CGRect
  /// Ordered just above this window, or just below it when `above` is false
  public var window: WindowID
  public var above: Bool
  /// A press on it focuses this window: a tab's segment of the tab indicator
  public var focuses: WindowID?
}

/// niri's tab indicator defaults (niri-config/src/appearance.rs:477-499): on the column's left,
/// `gap` from it, `width` wide, half the column tall, the tabs touching, square.
enum TabIndicator {
  static let gap = 5.0
  static let width = 4.0
  static let length = 0.5
}

extension Model {
  /// The decorations at a display frame, around windows as `shown` has them. `isShown` says
  /// whether the Dock shows a window now (a new one is held back until sized); `corners` gives a
  /// window's corners at a frame.
  public func decorations(
    shown: [WindowID: Shown], isShown: (WindowID) -> Bool, style: DecorationStyle,
    corners: (WindowID, CGRect) -> WindowCorners, at now: Double
  ) -> [Decoration] {
    // Where a window is seen, if it is
    func seen(_ window: WindowID) -> CGRect? {
      guard let want = shown[window], want.visible, isShown(window) else { return nil }
      return want.presented ?? want.frame ?? windows[window]?.actual
    }
    var result: [Decoration] = []
    let fullscreen = layout.fullscreenWindows
    // A ring around each workspace's active window (niri draws one per workspace, in the
    // inactive colour where the workspace or its display is not focused), and around a focused
    // window no workspace holds, a special one. None on a fullscreen window (tile.rs:1334-1341).
    var ringed = layout.displays.flatMap(\.workspaces).compactMap(\.activeWindow)
    if let focused = focusedWindow, !ringed.contains(focused) { ringed.append(focused) }
    for window in ringed where !fullscreen.contains(window) {
      guard let frame = seen(window) else { continue }
      let focused = window == focusedWindow
      // Fading in with its window as it opens
      let alpha = shown[window]?.alpha ?? 1
      result.append(
        ring(
          around: frame, corners: corners(window, frame), of: window,
          start: (focused ? style.start : DecorationStyle.inactive).faded(alpha),
          end: (focused ? style.end : DecorationStyle.inactive).faded(alpha), width: style.width))
    }
    for column in layout.displays.flatMap(\.workspaces).flatMap(\.columns)
    where column.isTabbed && !column.isFullscreen {
      guard let area = seen(column.activeWindow) else { continue }
      result += tabIndicator(
        column, area: area, active: column.activeWindow == focusedWindow, style: style)
    }
    if let hint = layout.insertHint(at: now)?.frame, let moving = layout.focusedWindow {
      // niri's insert hint is the ring's colour at half its alpha (appearance.rs:586-594), filled,
      // with the moved window's corners, under the moved window
      result.append(
        Decoration(
          frame: hint, corners: corners(moving, hint), shape: .filled,
          start: style.start.faded(0.5), end: style.end.faded(0.5), gradient: hint,
          window: moving, above: false))
    }
    return result
  }

  /// niri's focus ring: outside the window, its corners the window's grown by the width
  /// (tile.rs:545).
  private func ring(
    around frame: CGRect, corners: WindowCorners, of window: WindowID, start: RGBA, end: RGBA,
    width: Double
  ) -> Decoration {
    let outer = frame.insetBy(dx: -width, dy: -width)
    return Decoration(
      frame: outer,
      corners: WindowCorners(
        topLeft: corners.topLeft + width, topRight: corners.topRight + width,
        bottomLeft: corners.bottomLeft + width, bottomRight: corners.bottomRight + width),
      shape: .ring(width: width), start: start, end: end, gradient: outer, window: window,
      above: true)
  }

  /// niri's tab indicator (tab_indicator.rs:77-163, 165-275): a segment per tab, in the gap left
  /// of the column, centred on it; the active tab's in the ring's colours, the rest in the
  /// inactive colour, all at half alpha when the column is not focused. Edges fall on half points,
  /// so segments neither overlap nor part on a Retina screen.
  private func tabIndicator(_ column: Column, area: CGRect, active: Bool, style: DecorationStyle)
    -> [Decoration]
  {
    let count = column.tiles.count
    let length = (area.height * TabIndicator.length).rounded()
    let top = area.minY + ((area.height - length) / 2).rounded()
    let x = area.minX - TabIndicator.gap - TabIndicator.width
    func edge(_ index: Int) -> Double {
      top + (length * Double(index) / Double(count) * 2).rounded() / 2
    }
    let fade = active ? 1 : 0.5
    return column.tiles.indices.map { index in
      let frame = CGRect(
        x: x, y: edge(index), width: TabIndicator.width, height: edge(index + 1) - edge(index))
      let isActive = index == column.activeTile
      return Decoration(
        frame: frame, corners: WindowCorners(all: 0), shape: .filled,
        start: (isActive ? style.start : DecorationStyle.inactive).faded(fade),
        end: (isActive ? style.end : DecorationStyle.inactive).faded(fade), gradient: area,
        window: column.activeWindow, above: true, focuses: column.tiles[index].window)
    }
  }
}

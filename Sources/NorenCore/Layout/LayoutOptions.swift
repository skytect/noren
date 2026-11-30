// What the layout is told rather than works out: gaps, width presets, how focus moves the view,
// and how fast things move. Defaults are niri's (niri 0e0d706c niri-config/src/layout.rs and
// animations.rs) with the presets and centering Ivan chose for noren.

import CoreGraphics

/// When focusing a column moves the view to centre it (niri `CenterFocusedColumn`).
public enum Centering: Equatable, Sendable, Codable {
  /// Scroll only as far as needed to show the column.
  case never
  /// Always centre the focused column.
  case always
  /// Centre it only when it and the column focus came from cannot both fit.
  case onOverflow
}

public struct LayoutOptions: Equatable, Sendable, Codable {
  /// Points between columns, between tiles, and around the edges.
  public var gaps: Double
  /// The widths the width key steps through.
  public var presetWidths: [ColumnWidth]
  public var centering: Centering
  /// The view sliding and windows gliding.
  public var motion: SpringParameters
  /// A workspace switch.
  public var workspaceMotion: SpringParameters

  public init(
    gaps: Double = 16,
    presetWidths: [ColumnWidth] = [
      .proportion(1.0 / 3), .proportion(0.5), .proportion(2.0 / 3), .proportion(1),
    ],
    centering: Centering = .onOverflow,
    motion: SpringParameters = .view,
    workspaceMotion: SpringParameters = .workspace
  ) {
    self.gaps = gaps
    self.presetWidths = presetWidths
    self.centering = centering
    self.motion = motion
    self.workspaceMotion = workspaceMotion
  }

  /// The same options with every motion instant, for Reduce Motion or motion turned off.
  public var withoutMotion: LayoutOptions {
    var options = self
    options.motion = .instant
    options.workspaceMotion = .instant
    return options
  }
}

/// The space one workspace lays out in: the display's size, the part of it windows may use (less
/// the bar and any other edge reservations), both from the display's top-left, and the gaps.
struct LayoutArea: Equatable, Sendable {
  var view: CGSize
  var work: CGRect
  var gaps: Double
}

/// The difference between two frames, edge by edge. Not a CGRect, since CGRect standardizes a
/// negative width away.
struct FrameDelta: Equatable, Sendable {
  var x = 0.0
  var y = 0.0
  var width = 0.0
  var height = 0.0

  init(x: Double = 0, y: Double = 0, width: Double = 0, height: Double = 0) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  /// `shown` minus `laidOut`.
  init(from laidOut: CGRect, to shown: CGRect) {
    self.init(
      x: shown.origin.x - laidOut.origin.x, y: shown.origin.y - laidOut.origin.y,
      width: shown.size.width - laidOut.size.width, height: shown.size.height - laidOut.size.height)
  }

  /// `frame` moved by this delta.
  func applied(to frame: CGRect) -> CGRect {
    CGRect(
      x: frame.origin.x + x, y: frame.origin.y + y, width: frame.size.width + width,
      height: frame.size.height + height)
  }

  var isNegligible: Bool { max(abs(x), abs(y), abs(width), abs(height)) < 0.5 }
}

/// A shown frame's distance from its laid-out frame, each edge gliding back to zero on its own
/// spring. A new distance keeps each spring's velocity, so a window caught mid-glide carries on.
struct FrameMotion: Equatable, Sendable {
  private var x: Spring
  private var y: Spring
  private var width: Spring
  private var height: Spring

  /// Motion from `offset` (shown minus laid out) at `now`, continuing `previous` if there was one.
  init(offset: FrameDelta, previous: FrameMotion?, at now: Double, parameters: SpringParameters) {
    func spring(_ value: Double, _ old: Spring?) -> Spring {
      Spring(
        from: value, to: 0, velocity: old?.velocity(at: now) ?? 0, at: now,
        parameters: parameters)
    }
    x = spring(offset.x, previous?.x)
    y = spring(offset.y, previous?.y)
    width = spring(offset.width, previous?.width)
    height = spring(offset.height, previous?.height)
  }

  /// The offset at `time`.
  func offset(at time: Double) -> FrameDelta {
    FrameDelta(
      x: x.value(at: time), y: y.value(at: time), width: width.value(at: time),
      height: height.value(at: time))
  }

  func isSettled(at time: Double) -> Bool {
    x.isSettled(at: time) && y.isSettled(at: time) && width.isSettled(at: time)
      && height.isSettled(at: time)
  }

  /// Holds the motion where it starts until `deadline`, if it began at `now` (Spring.hold).
  mutating func hold(from now: Double, until deadline: Double) {
    x.hold(from: now, until: deadline)
    y.hold(from: now, until: deadline)
    width.hold(from: now, until: deadline)
    height.hold(from: now, until: deadline)
  }

  mutating func release(at now: Double) {
    x.release(at: now)
    y.release(at: now)
    width.release(at: now)
    height.release(at: now)
  }
}

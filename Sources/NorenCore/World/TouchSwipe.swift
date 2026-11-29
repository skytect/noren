// Trackpad fingers to the World's gestures, niri's map (Ivan's pick): three fingers sideways move
// the view, three fingers up and down switch workspaces, and four fingers drive the overview:
// pinching in or swiping up opens it, spreading out or swiping down closes it, following the
// fingers all the way, and the Layout springs it to an end on lift (niri's four-finger swipe,
// input/mod.rs:4417-4620; the pinch is Ivan's, as macOS's own). Content follows the fingers, as
// with natural scrolling. Distances come in trackpad widths and heights (0 to 1) and go out in
// niri's touchpad units, which the Layout scales: a whole pad's width sideways is a working area's
// width (niri's 1200), half the pad's height one workspace (niri's 300), and `overviewTravel` up
// or `pinchTravel` in the whole overview (niri's 300).

import Foundation

public struct TouchSwipe: Equatable, Sendable {
  /// Units for a whole pad's width, and for its whole height
  public static let unitsAcross = 1200.0
  public static let unitsUp = 600.0
  /// How far the fingers go before the swipe takes its direction, in pad widths
  public static let hysteresis = 0.03
  /// How far four fingers go up to open the overview all the way, in pad heights
  public static let overviewTravel = 0.12
  /// How much closer four fingers come to their middle to open the overview all the way, in pad
  /// sizes (`TouchFrame.spread`)
  public static let pinchTravel = 0.06

  private enum Phase: Equatable, Sendable {
    case idle
    /// Fingers down, no direction yet
    case armed(fingers: Int, device: Int, x: Double, y: Double, spread: Double)
    case view(device: Int, x: Double)
    case workspaces(device: Int, y: Double)
    /// Four fingers moving the overview, by their spread when pinching, else by their height;
    /// `last` is that measure in the frame before
    case overview(device: Int, pinch: Bool, last: Double)
    /// This touch has done what it does; nothing more until every finger lifts
    case spent
  }

  private var phase = Phase.idle

  public init() {}

  /// The gestures `frame` makes, in order.
  public mutating func follow(_ frame: TouchFrame) -> [Gesture] {
    switch phase {
    case .idle:
      if frame.fingers == 3 || frame.fingers == 4 { phase = Self.armed(on: frame) }
      return []
    case .armed(let fingers, let device, let x, let y, let spread):
      guard frame.device == device else { return [] }
      guard frame.fingers == fingers else {
        // Fingers land one after another: a fourth after three is a four-finger touch, timed
        // from when it lands
        if frame.fingers == 3 || frame.fingers == 4 {
          phase = Self.armed(on: frame)
        } else {
          phase = frame.fingers == 0 ? .idle : .spent
        }
        return []
      }
      let dx = frame.x - x
      let dy = frame.y - y
      if fingers == 4 {
        // A pinch moves the fingers apart or together more than their middle travels
        let squeeze = spread - frame.spread
        let travel = hypot(dx, dy)
        guard max(abs(squeeze), travel) >= Self.hysteresis else { return [] }
        let pinch = abs(squeeze) > travel
        phase = .overview(device: device, pinch: pinch, last: pinch ? frame.spread : frame.y)
        return [
          .overviewBegan,
          .overviewMoved(
            delta: Self.overviewUnits(pinch: pinch, by: pinch ? squeeze : dy),
            time: frame.time),
        ]
      }
      guard max(abs(dx), abs(dy)) >= Self.hysteresis else { return [] }
      if abs(dx) >= abs(dy) {
        phase = .view(device: device, x: frame.x)
        return [.viewBegan(), .viewMoved(delta: -dx * Self.unitsAcross, time: frame.time)]
      }
      phase = .workspaces(device: device, y: frame.y)
      return [.workspaceBegan(), .workspaceMoved(delta: dy * Self.unitsUp, time: frame.time)]
    case .view(let device, let x):
      guard frame.device == device, frame.fingers == 3 else {
        phase = frame.fingers == 0 ? .idle : .spent
        return [.viewEnded]
      }
      phase = .view(device: device, x: frame.x)
      return [.viewMoved(delta: -(frame.x - x) * Self.unitsAcross, time: frame.time)]
    case .workspaces(let device, let y):
      guard frame.device == device, frame.fingers == 3 else {
        phase = frame.fingers == 0 ? .idle : .spent
        return [.workspaceEnded]
      }
      phase = .workspaces(device: device, y: frame.y)
      return [.workspaceMoved(delta: (frame.y - y) * Self.unitsUp, time: frame.time)]
    case .overview(let device, let pinch, let last):
      guard frame.device == device, frame.fingers == 4 else {
        phase = frame.fingers == 0 ? .idle : .spent
        return [.overviewEnded]
      }
      let now = pinch ? frame.spread : frame.y
      phase = .overview(device: device, pinch: pinch, last: now)
      let moved = pinch ? last - now : now - last
      return [.overviewMoved(delta: Self.overviewUnits(pinch: pinch, by: moved), time: frame.time)]
    case .spent:
      if frame.fingers == 0 { phase = .idle }
      return []
    }
  }

  /// The trackpad came back (after sleep): any touch under way is over.
  public mutating func reset() -> [Gesture] {
    defer { phase = .idle }
    switch phase {
    case .view: return [.viewEnded]
    case .workspaces: return [.workspaceEnded]
    case .overview: return [.overviewEnded]
    default: return []
    }
  }

  /// Fingers just down on `frame`'s trackpad, no direction yet.
  private static func armed(on frame: TouchFrame) -> Phase {
    .armed(
      fingers: frame.fingers, device: frame.device, x: frame.x, y: frame.y, spread: frame.spread)
  }

  /// Touchpad travel toward an open overview for fingers coming `moved` closer together when
  /// pinching, else going `moved` up.
  private static func overviewUnits(pinch: Bool, by moved: Double) -> Double {
    moved / (pinch ? pinchTravel : overviewTravel) * Layout.overviewGestureTravel
  }
}

/// One finger on a trackpad, as MultitouchSupport reports it.
public struct Contact: Equatable, Sendable {
  /// MultitouchSupport's touch state: 1 start, 2 hover, 3 make, 4 touching, 5 break, 6 linger,
  /// 7 leave.
  public let state: Int
  public let x: Double
  public let y: Double

  public init(state: Int, x: Double, y: Double) {
    self.state = state
    self.x = x
    self.y = y
  }
}

/// One trackpad frame: how many fingers are on the pad, where their middle is, and how far apart
/// they are.
public struct TouchFrame: Equatable, Sendable {
  /// Which trackpad; a swipe follows the one it started on.
  public let device: Int
  public let fingers: Int
  public let x: Double
  public let y: Double
  /// The fingers' mean distance from their middle, in pad sizes: smaller as they pinch
  public let spread: Double
  public let time: Double

  public init(device: Int, fingers: Int, x: Double, y: Double, spread: Double = 0, time: Double) {
    self.device = device
    self.fingers = fingers
    self.x = x
    self.y = y
    self.spread = spread
    self.time = time
  }

  /// The frame of `contacts`: those making, holding or breaking contact count as on the pad;
  /// hovering and lingering ones do not.
  public init(device: Int, time: Double, contacts: [Contact]) {
    let down = contacts.filter { (3...5).contains($0.state) }
    let count = Double(max(down.count, 1))
    let x = down.map(\.x).reduce(0, +) / count
    let y = down.map(\.y).reduce(0, +) / count
    self.init(
      device: device, fingers: down.count, x: x, y: y,
      spread: down.map { hypot($0.x - x, $0.y - y) }.reduce(0, +) / count, time: time)
  }
}

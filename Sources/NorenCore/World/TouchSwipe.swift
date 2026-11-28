// Trackpad fingers to the World's gestures, niri's map (Ivan's pick): three fingers sideways move
// the view, three fingers up and down switch workspaces, four fingers up open the overview.
// Content follows the fingers, as with natural scrolling. Distances come in trackpad widths and
// heights (0 to 1) and go out in niri's touchpad units, which the Layout scales: a whole pad's
// width sideways is a working area's width (niri's 1200), half the pad's height one workspace
// (niri's 300).

public struct TouchSwipe: Equatable, Sendable {
  /// Units for a whole pad's width, and for its whole height
  public static let unitsAcross = 1200.0
  public static let unitsUp = 600.0
  /// How far the fingers go before the swipe takes its direction, in pad widths
  public static let hysteresis = 0.03
  /// How far four fingers go up to open the overview, in pad heights
  public static let overviewTravel = 0.12

  private enum Phase: Equatable, Sendable {
    case idle
    /// Fingers down, no direction yet
    case armed(fingers: Int, device: Int, x: Double, y: Double)
    case view(device: Int, x: Double)
    case workspaces(device: Int, y: Double)
    /// This touch has done what it does; nothing more until every finger lifts
    case spent
  }

  private var phase = Phase.idle

  public init() {}

  /// The gestures `frame` makes, in order.
  public mutating func follow(_ frame: TouchFrame) -> [Gesture] {
    switch phase {
    case .idle:
      if frame.fingers == 3 || frame.fingers == 4 {
        phase = .armed(fingers: frame.fingers, device: frame.device, x: frame.x, y: frame.y)
      }
      return []
    case .armed(let fingers, let device, let x, let y):
      guard frame.device == device else { return [] }
      guard frame.fingers == fingers else {
        // Fingers land one after another: a fourth after three is a four-finger touch, timed
        // from when it lands
        if frame.fingers == 3 || frame.fingers == 4 {
          phase = .armed(fingers: frame.fingers, device: device, x: frame.x, y: frame.y)
        } else {
          phase = frame.fingers == 0 ? .idle : .spent
        }
        return []
      }
      let dx = frame.x - x
      let dy = frame.y - y
      if fingers == 4 {
        guard dy >= Self.overviewTravel else { return [] }
        phase = .spent
        return [.overview]
      }
      guard max(abs(dx), abs(dy)) >= Self.hysteresis else { return [] }
      if abs(dx) >= abs(dy) {
        phase = .view(device: device, x: frame.x)
        return [.viewBegan, .viewMoved(delta: -dx * Self.unitsAcross, time: frame.time)]
      }
      phase = .workspaces(device: device, y: frame.y)
      return [.workspaceBegan, .workspaceMoved(delta: dy * Self.unitsUp, time: frame.time)]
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
    default: return []
    }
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

/// One trackpad frame: how many fingers are on the pad, and where their middle is.
public struct TouchFrame: Equatable, Sendable {
  /// Which trackpad; a swipe follows the one it started on.
  public let device: Int
  public let fingers: Int
  public let x: Double
  public let y: Double
  public let time: Double

  public init(device: Int, fingers: Int, x: Double, y: Double, time: Double) {
    self.device = device
    self.fingers = fingers
    self.x = x
    self.y = y
    self.time = time
  }

  /// The frame of `contacts`: those making, holding or breaking contact count as on the pad;
  /// hovering and lingering ones do not.
  public init(device: Int, time: Double, contacts: [Contact]) {
    let down = contacts.filter { (3...5).contains($0.state) }
    let count = Double(max(down.count, 1))
    self.init(
      device: device, fingers: down.count, x: down.map(\.x).reduce(0, +) / count,
      y: down.map(\.y).reduce(0, +) / count, time: time)
  }
}

// Whether a finger is on a touchscreen, from when its digitizer sends reports. macOS hands a touch
// to no other app: no mouse, gesture or touch event reaches an event tap or a global monitor, the
// pointer stays where it was, and MultitouchSupport has no frames for a screen. What other apps
// can read (with Input Monitoring) is the digitizer's own report stream: some two hundred reports a
// second while a finger is down, moving or still, and nothing once it lifts.
//
// The digitizer also scans briefly every second or two with no finger down: about 50 ms of
// reports. A run of reports counts as a touch once it has lasted longer than that, and the touch
// ends once no report has come for a little more than the longest gap measured between two reports
// of one touch.
//
// Times are in seconds, from any one clock.

/// A touchscreen's report stream, read as a finger landing and lifting.
public struct TouchStream: Sendable {
  /// How long reports must keep coming before they are a touch: longer than an idle scan
  public static let landing = 0.08
  /// How long without a report before the finger has lifted
  public static let lift = 0.05

  public enum Change: Equatable, Sendable {
    case landed
    case lifted
  }

  /// When the run of reports going on began, and when its latest came
  private var run: (first: Double, last: Double)?
  /// Whether the run going on counts as a touch
  public private(set) var isDown = false

  public init() {}

  /// Follows a report that came at `time`: `.landed` when it makes its run a touch, `.lifted`
  /// when it comes after a gap that ended a touch not yet looked at.
  public mutating func report(at time: Double) -> Change? {
    guard let run, time - run.last <= Self.lift else {
      run = (time, time)
      if !isDown { return nil }
      isDown = false
      return .lifted
    }
    self.run = (run.first, time)
    guard !isDown, time - run.first >= Self.landing else { return nil }
    isDown = true
    return .landed
  }

  /// `.lifted` when, at `time`, a touch has had no report for longer than `lift`
  public mutating func look(at time: Double) -> Change? {
    guard isDown, let run, time - run.last > Self.lift else { return nil }
    isDown = false
    self.run = nil
    return .lifted
  }
}

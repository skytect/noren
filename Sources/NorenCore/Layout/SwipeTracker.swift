// Finger motion during a swipe: where it has got to, how fast it is going, and where it would come
// to rest if let go now. Ported from niri 0e0d706c src/input/swipe_tracker.rs, with times in
// seconds. The velocity is the average over the last 150 ms, so one jittery frame at lift-off does
// not decide where the view lands.

import Foundation

/// The readings of one swipe, in the caller's distance unit.
public struct SwipeTracker: Equatable, Sendable {
  /// How far back readings count toward the velocity (niri `HISTORY_LIMIT`).
  public static let history = 0.150
  /// The touchpad's deceleration per millisecond for the projected end (niri
  /// `DECELERATION_TOUCHPAD`).
  public static let deceleration = 0.997

  private struct Reading: Equatable, Sendable {
    let delta: Double
    let time: Double
  }

  private var readings: [Reading] = []
  /// The total distance moved so far.
  public private(set) var position: Double = 0

  public init() {}

  /// Adds a reading of `delta` at `time`. A reading older than the last is dropped, as niri does.
  public mutating func push(_ delta: Double, at time: Double) {
    if let last = readings.last, time < last.time { return }
    readings.append(Reading(delta: delta, time: time))
    position += delta
    readings.removeAll { time > $0.time + Self.history }
  }

  /// The average velocity over the readings kept, in units per second.
  public var velocity: Double {
    guard let first = readings.first, let last = readings.last else { return 0 }
    let span = last.time - first.time
    guard span > 0 else { return 0 }
    return readings.reduce(0) { $0 + $1.delta } / span
  }

  /// Where the swipe would stop after decelerating from its current velocity.
  public var projectedEnd: Double {
    position - velocity / (1000 * log(Self.deceleration))
  }
}

/// Resistance past a limit: the further past, the less each extra unit moves. Ported from niri
/// 0e0d706c src/rubber_band.rs.
public struct RubberBand: Equatable, Sendable {
  public let stiffness: Double
  public let limit: Double

  public init(stiffness: Double, limit: Double) {
    self.stiffness = stiffness
    self.limit = limit
  }

  /// niri's workspace switch band (src/layout/monitor.rs:39-42).
  public static let workspaces = RubberBand(stiffness: 0.5, limit: 0.05)
  /// niri's overview open and close band (src/layout/mod.rs:105-108).
  public static let overview = RubberBand(stiffness: 0.5, limit: 0.05)

  /// How far `excess` past the limit shows.
  public func band(_ excess: Double) -> Double {
    (1 - 1 / (excess * stiffness / limit + 1)) * limit
  }

  /// The slope of `band` at `excess`.
  public func derivative(_ excess: Double) -> Double {
    stiffness * limit * limit / pow(stiffness * excess + limit, 2)
  }

  /// `value` inside `lower...upper`, banded past either end.
  public func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
    let clamped = min(max(value, lower), upper)
    let sign: Double = value < clamped ? -1 : 1
    return clamped + sign * band(abs(value - clamped))
  }

  /// The slope of `clamp` at `value`: 1 inside the range, the band's slope outside.
  public func clampDerivative(_ value: Double, lower: Double, upper: Double) -> Double {
    if lower <= value && value <= upper { return 1 }
    let clamped = min(max(value, lower), upper)
    return derivative(abs(value - clamped))
  }
}

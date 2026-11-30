// The one spring every motion in the layout uses: the view sliding, columns gliding, workspaces
// switching. It is solved in closed form, so a value at any time is exact however frames fall,
// and a re-aim starts from where the spring is, at the speed it is going. niri restarts its view
// animation at zero velocity on re-aim and notes that as a FIXME (niri 0e0d706c
// src/layout/scrolling.rs:757-765); keeping the velocity is what makes a key pressed mid-slide
// carry on smoothly.
//
// Times are in seconds on the caller's clock; values are in whatever unit the spring moves (points
// for frames, workspace indices for a switch).

import Foundation

/// How a spring moves: Apple's damping ratio and response, which map to niri's damping ratio and
/// stiffness with a mass of 1 (stiffness = (2 pi / response)^2).
public struct SpringParameters: Equatable, Sendable, Codable {
  /// 1 is critically damped: the fastest approach with no overshoot.
  public let dampingRatio: Double
  /// The period of the undamped spring in seconds. 0 means no motion: the spring is at its target
  /// at once, which is how motion is turned off without a second code path.
  public let response: Double

  public init(dampingRatio: Double, response: Double) {
    self.dampingRatio = max(dampingRatio, 0.01)
    self.response = max(response, 0)
  }

  /// niri's parameters (its config's `damping-ratio` and `stiffness`).
  public init(dampingRatio: Double, stiffness: Double) {
    self.init(dampingRatio: dampingRatio, response: 2 * Double.pi / stiffness.squareRoot())
  }

  /// niri's horizontal view movement, window movement and window resize: damping 1, stiffness 800
  /// (niri-config/src/animations.rs:264-301).
  public static let view = SpringParameters(dampingRatio: 1, stiffness: 800)
  /// niri's workspace switch: damping 1, stiffness 1000 (niri-config/src/animations.rs:151-152).
  public static let workspace = SpringParameters(dampingRatio: 1, stiffness: 1000)
  /// No motion.
  public static let instant = SpringParameters(dampingRatio: 1, response: 0)
}

/// A value moving toward a target, from a start value and velocity at a start time.
public struct Spring: Equatable, Sendable {
  public let parameters: SpringParameters
  public private(set) var target: Double
  /// How close to the target, and how slow, counts as at rest, in the spring's unit.
  public let precision: Double
  private var start: Double
  private var from: Double
  private var initialVelocity: Double

  /// A spring at `from` moving at `velocity` when `time` is `now`, toward `target`.
  public init(
    from: Double, to target: Double, velocity: Double = 0, at now: Double,
    parameters: SpringParameters, precision: Double = 0.1
  ) {
    self.parameters = parameters
    self.target = target
    self.precision = precision
    self.start = now
    self.from = from
    self.initialVelocity = velocity
  }

  /// Where the spring is at `time`: exactly its target once at rest.
  public func value(at time: Double) -> Double {
    target + motion(at: time).position
  }

  /// How fast the spring moves at `time`, in units per second.
  public func velocity(at time: Double) -> Double {
    motion(at: time).velocity
  }

  /// Whether the spring has come to rest at its target by `time`.
  public func isSettled(at time: Double) -> Bool {
    let state = displacement(at: time)
    return abs(state.position) < precision && abs(state.velocity) < precision * 10
  }

  /// The displacement, snapped to none once at rest, so a settled frame is exact.
  private func motion(at time: Double) -> (position: Double, velocity: Double) {
    isSettled(at: time) ? (0, 0) : displacement(at: time)
  }

  /// Aims the spring at `newTarget` from where it is at `now`, keeping its velocity.
  public mutating func retarget(to newTarget: Double, at now: Double) {
    let state = motion(at: now)
    from = target + state.position
    initialVelocity = state.velocity
    start = now
    target = newTarget
  }

  /// Holds a motion begun at `now` or later where it starts until `deadline`, when it sets off as
  /// it would have at `now`; one already under way runs on.
  public mutating func hold(from now: Double, until deadline: Double) {
    if start >= now { start = max(start, deadline) }
  }

  /// Sets a held motion off at `now` rather than at its deadline.
  public mutating func release(at now: Double) {
    start = min(start, now)
  }

  /// Moves the whole motion by `delta`, as when the frame it is measured in moves under it.
  public mutating func shift(by delta: Double) {
    from += delta
    target += delta
  }

  /// The offset from the target and its rate at `time`, from the closed-form solution of
  /// x'' + 2 zeta w x' + w^2 x = 0.
  private func displacement(at time: Double) -> (position: Double, velocity: Double) {
    let x0 = from - target
    let v0 = initialVelocity
    let t = max(time - start, 0)
    guard parameters.response > 0 else { return (0, 0) }
    let omega = 2 * Double.pi / parameters.response
    let zeta = parameters.dampingRatio
    if abs(zeta - 1) < 1e-6 {
      let decay = exp(-omega * t)
      let b = v0 + omega * x0
      return ((x0 + b * t) * decay, (b - omega * (x0 + b * t)) * decay)
    }
    if zeta < 1 {
      let omegaD = omega * (1 - zeta * zeta).squareRoot()
      let decay = exp(-zeta * omega * t)
      let b = (v0 + zeta * omega * x0) / omegaD
      let cosine = cos(omegaD * t)
      let sine = sin(omegaD * t)
      let position = decay * (x0 * cosine + b * sine)
      let velocity =
        decay * (omegaD * (b * cosine - x0 * sine)) - zeta * omega * position
      return (position, velocity)
    }
    let root = (zeta * zeta - 1).squareRoot()
    let r1 = -omega * (zeta - root)
    let r2 = -omega * (zeta + root)
    let c2 = (v0 - r1 * x0) / (r2 - r1)
    let c1 = x0 - c2
    let e1 = exp(r1 * t)
    let e2 = exp(r2 * t)
    return (c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2)
  }
}

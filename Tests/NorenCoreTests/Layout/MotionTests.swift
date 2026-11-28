import Foundation
import NorenCore
import Testing

@Suite struct SpringTests {
  @Test func `a spring comes to rest at its target`() {
    let spring = Spring(from: 0, to: 500, at: 0, parameters: .view)

    #expect(!spring.isSettled(at: 0.1))
    #expect(spring.isSettled(at: 1))
    #expect(abs(spring.value(at: 1) - 500) < 0.1)
  }

  @Test func `a critically damped spring does not overshoot`() {
    let spring = Spring(from: 0, to: 100, at: 0, parameters: .view)

    let samples = stride(from: 0.0, through: 1, by: 0.01).map { spring.value(at: $0) }

    #expect(samples.allSatisfy { $0 <= 100 })
  }

  @Test func `re-aiming keeps the position and the velocity`() {
    var spring = Spring(from: 0, to: 500, at: 0, parameters: .view)
    let position = spring.value(at: 0.05)
    let velocity = spring.velocity(at: 0.05)

    spring.retarget(to: -200, at: 0.05)

    #expect(abs(spring.value(at: 0.05) - position) < 1e-9)
    #expect(abs(spring.velocity(at: 0.05) - velocity) < 1e-9)
  }

  @Test(arguments: [0.5, 1.0, 1.5])
  func `the velocity is the rate of the position`(dampingRatio: Double) {
    let spring = Spring(
      from: 0, to: 300, velocity: 2000, at: 0,
      parameters: SpringParameters(dampingRatio: dampingRatio, stiffness: 800))
    let step = 1e-6

    let rate = (spring.value(at: 0.1 + step) - spring.value(at: 0.1 - step)) / (2 * step)

    #expect(abs(rate - spring.velocity(at: 0.1)) < 1e-3)
  }

  @Test func `motion off puts the spring at its target at once`() {
    let spring = Spring(from: 0, to: 500, velocity: 100, at: 3, parameters: .instant)

    #expect(spring.value(at: 3) == 500)
    #expect(spring.isSettled(at: 3))
  }

  @Test func `niri's stiffness 800 is a response of about 0.22 seconds`() {
    #expect(abs(SpringParameters.view.response - 0.2221) < 0.0001)
  }
}

@Suite struct SwipeTrackerTests {
  @Test func `the velocity averages the last 150 ms`() {
    var tracker = SwipeTracker()
    tracker.push(1000, at: 0)
    tracker.push(10, at: 0.5)
    tracker.push(10, at: 0.6)

    // The first reading is too old to count: 20 units over 0.1 s.
    #expect(abs(tracker.velocity - 200) < 1e-9)
    #expect(tracker.position == 1020)
  }

  @Test func `a reading older than the last is ignored`() {
    var tracker = SwipeTracker()
    tracker.push(10, at: 1)
    tracker.push(50, at: 0.5)

    #expect(tracker.position == 10)
  }

  @Test func `the projected end coasts about a third of a second at the release velocity`() {
    var tracker = SwipeTracker()
    tracker.push(0, at: 0)
    tracker.push(100, at: 0.1)

    // 1000 units/s, decelerating by 0.997 a millisecond: 1000 / (1000 * -ln 0.997) = 332.8.
    #expect(abs(tracker.projectedEnd - (100 + 332.83)) < 0.01)
  }

  @Test func `the rubber band resists past the end and not inside`() {
    let band = RubberBand.workspaces

    #expect(band.clamp(0.5, lower: 0, upper: 1) == 0.5)
    // One whole workspace past the end shows as 0.05 * (1 - 1/11).
    #expect(abs(band.clamp(-1, lower: 0, upper: 1) + 0.045_454) < 1e-6)
    #expect(band.clampDerivative(0.5, lower: 0, upper: 1) == 1)
    #expect(band.clampDerivative(1.5, lower: 0, upper: 1) < 1)
  }
}

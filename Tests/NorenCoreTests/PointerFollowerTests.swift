import CoreGraphics
import NorenCore
import Testing

@Suite struct PointerFollowerTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)
  let upper = CGRect(x: 0, y: 0, width: 1000, height: 800)
  let lower = CGRect(x: 0, y: 800, width: 1000, height: 800)

  /// Two displays, one above the other, each with a 30-point bar; window 1 on the upper one,
  /// focused
  func world() -> Model {
    var model = Model(config: config)
    _ = model.reduce(
      .displays([
        DisplayFacts(
          id: DisplayID("upper"), number: 1, frame: upper,
          workArea: upper.inset(by: 30)),
        DisplayFacts(
          id: DisplayID("lower"), number: 2, frame: lower,
          workArea: lower.inset(by: 30)),
      ]), at: 0, config: config)
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 1, pid: 10, bundleID: "app", appName: "App", title: "1", kind: .tile,
          frame: CGRect(x: 0, y: 0, width: 300, height: 300))),
      at: 1, config: config)
    return model
  }

  @Test func `the first focus is not followed`() {
    var follower = PointerFollower()

    #expect(follower.target(for: world(), pointer: CGPoint(x: 500, y: 1200)) == nil)
  }

  @Test func `focus moving to an empty workspace on another display takes the pointer there`() {
    var model = world()
    var follower = PointerFollower()
    _ = follower.target(for: model, pointer: CGPoint(x: 100, y: 400))

    _ = model.reduce(.command(.layout(.focusDisplay(1))), at: 2, config: config)
    let target = follower.target(for: model, pointer: CGPoint(x: 100, y: 400))

    #expect(target == CGPoint(x: 500, y: 1215))
  }

  @Test func `focus moving to a window takes the pointer to where it settles`() {
    var model = world()
    var follower = PointerFollower()
    _ = model.reduce(.command(.layout(.focusDisplay(1))), at: 2, config: config)
    _ = follower.target(for: model, pointer: CGPoint(x: 500, y: 1200))

    _ = model.reduce(.command(.focusWindow(1)), at: 3, config: config)
    let target = follower.target(for: model, pointer: CGPoint(x: 500, y: 1200))

    #expect(target.map { upper.contains($0) } == true)
  }

  @Test func `focus moving along the columns moves the pointer only across`() {
    var model = world()
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 2, pid: 10, bundleID: "app", appName: "App", title: "2", kind: .tile,
          frame: CGRect(x: 0, y: 0, width: 300, height: 300))),
      at: 2, config: config)
    var follower = PointerFollower()
    _ = follower.target(for: model, pointer: CGPoint(x: 900, y: 333))

    _ = model.reduce(.command(.layout(.focus(.left))), at: 3, config: config)
    let target = follower.target(for: model, pointer: CGPoint(x: 900, y: 333))

    let window = model.layout.placements(at: 3).first { $0.window == 1 }?.target
    #expect(target?.y == 333)
    #expect(target.map { window?.contains($0) == true } == true)
  }

  @Test func `a pointer on the bar stays where the click was`() {
    var model = world()
    var follower = PointerFollower()
    _ = follower.target(for: model, pointer: CGPoint(x: 100, y: 10))

    _ = model.reduce(.command(.layout(.focusDisplay(1))), at: 2, config: config)

    #expect(follower.target(for: model, pointer: CGPoint(x: 100, y: 10)) == nil)
  }
}

extension CGRect {
  fileprivate func inset(by bar: CGFloat) -> CGRect {
    CGRect(x: minX, y: minY + bar, width: width, height: height - bar)
  }
}

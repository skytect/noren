import CoreGraphics
import NorenCore
import Testing

@Suite struct OverviewTests {
  /// Windows 1 and 2 on the first workspace of `top`, 3 on the second, 4 on the third, the
  /// first shown; motion off unless `motion`
  func model(motion: Bool = false) -> Model {
    let options = LayoutOptions(gaps: 10)
    var layout = Layout(displays: [top], options: motion ? options : options.withoutMotion)
    let commands: [LayoutCommand] = [
      .open(1), .open(2), .focus(.down), .open(3), .focus(.down), .open(4),
      .focusWorkspace(0),
    ]
    for command in commands { layout.apply(command, at: 0) }
    layout.advance(to: rest)
    return Model(layout: layout)
  }

  func reduce(_ model: inout Model, _ events: [Event], at now: Double) {
    let config = WorldConfig(layout: model.layout.options)
    for event in events { _ = model.reduce(event, at: now, config: config) }
  }

  /// Where window `id` is seen at `time`, through the overview's zoom
  func seen(_ model: Model, _ id: WindowID, at time: Double) -> CGRect {
    let zoom = model.layout.overview(of: model.layout.displays[0], at: time)
    return zoom.presented(model.layout.placements(at: time).first { $0.window == id }!.frame)
  }

  @Test func `a pinch opens the overview as far as the fingers have gone`() {
    var model = model(motion: true)

    reduce(&model, [.gesture(.overviewBegan)], at: rest)
    reduce(&model, [.gesture(.overviewMoved(delta: 100, time: rest + 0.1))], at: rest + 0.1)

    #expect(abs(model.layout.overviewProgress(at: rest + 0.1) - 1.0 / 3) < 1e-9)
    #expect(abs(model.layout.overviewZoom(at: rest + 0.1) - 5.0 / 6) < 1e-9)
  }

  @Test(arguments: [(100.0, false), (200.0, true)])
  func `let go still, the overview springs to the end it is nearer`(travel: Double, opens: Bool) {
    var model = model(motion: true)

    reduce(&model, [.gesture(.overviewBegan)], at: rest)
    reduce(&model, [.gesture(.overviewMoved(delta: travel, time: rest + 0.1))], at: rest + 0.1)
    reduce(&model, [.gesture(.overviewEnded)], at: rest + 1)

    #expect(model.overviewShown == opens)
    #expect(model.layout.overviewProgress(at: rest + 3) == (opens ? 1 : 0))
  }

  @Test func `four fingers swiped down close the open overview`() {
    var model = model(motion: true)
    reduce(&model, [.command(.toggleOverview)], at: rest)
    var swipe = TouchSwipe()
    let frames = [
      TouchFrame(device: 1, fingers: 4, x: 0.5, y: 0.6, spread: 0.2, time: 2 * rest),
      TouchFrame(device: 1, fingers: 4, x: 0.5, y: 0.5, spread: 0.2, time: 2 * rest + 0.1),
      TouchFrame(device: 1, fingers: 4, x: 0.5, y: 0.45, spread: 0.2, time: 2 * rest + 0.2),
      TouchFrame(device: 1, fingers: 0, x: 0, y: 0, time: 2 * rest + 1),
    ]

    for frame in frames {
      reduce(&model, swipe.follow(frame).map { .gesture($0) }, at: frame.time)
    }

    #expect(!model.overviewShown)
    #expect(model.layout.overviewProgress(at: 4 * rest) == 0)
  }

  @Test func `two fingers scrolling in the overview move through the whole stack`() {
    var model = model()
    reduce(&model, [.command(.toggleOverview)], at: rest)
    var scroll = OverviewScroll()
    let point = CGPoint(x: 505, y: 400)
    let events = [
      ScrollEvent(point: point, dx: 0, dy: -160, isPrecise: true, phase: .began, time: rest),
      ScrollEvent(point: point, dx: 0, dy: -160, isPrecise: true, phase: .changed, time: rest),
      ScrollEvent(point: point, dx: 0, dy: -160, isPrecise: true, phase: .changed, time: rest),
      ScrollEvent(point: point, dx: 0, dy: 0, isPrecise: true, phase: .ended, time: rest + 1),
    ]

    for event in events { reduce(&model, scroll.follow(event), at: event.time) }

    // 480 points at half size go as far as 600 of the fingers' travel at full size: two
    // workspaces down, past the one either side a swipe outside the overview reaches
    #expect(model.layout.displays[0].activeWorkspace == 2)
  }

  @Test func `a window dragged in the overview lands on the workspace it is let go over`() {
    var model = model()
    reduce(&model, [.command(.toggleOverview)], at: rest)
    let start = seen(model, 1, at: rest)
    // The second workspace's band starts at 640 at half size: 400 + (880 - 400) / 2
    let over = CGPoint(x: 505, y: 700)

    reduce(
      &model, [.gesture(.moveBegan(1, at: CGPoint(x: start.midX, y: start.midY)))], at: rest)
    reduce(&model, [.gesture(.moveTracked(to: over, time: rest + 0.1))], at: rest + 0.1)
    reduce(&model, [.gesture(.moveEnded)], at: rest + 0.2)

    #expect(model.layout.workspace(of: 1) == model.layout.displays[0].workspaces[1].id)
    #expect(model.layout.displays[0].activeWorkspace == 0)
    #expect(model.overviewShown)
  }

  @Test func `a window held over a workspace in the overview shows it, and the overview closes`() {
    var model = model()
    reduce(&model, [.command(.toggleOverview)], at: rest)
    let start = seen(model, 1, at: rest)
    reduce(
      &model, [.gesture(.moveBegan(1, at: CGPoint(x: start.midX, y: start.midY)))], at: rest)
    reduce(
      &model, [.gesture(.moveTracked(to: CGPoint(x: 505, y: 700), time: rest + 0.1))],
      at: rest + 0.1)

    let due = model.due
    reduce(&model, [.clock], at: rest + 1)

    #expect(due == rest + 0.1 + 0.75)
    #expect(model.layout.displays[0].activeWorkspace == 1)
    #expect(!model.overviewShown)
    #expect(model.layout.movingWindow == 1)
  }

  @Test func `a window clicked in the overview is focused and the overview closes`() {
    var model = model()
    reduce(&model, [.command(.toggleOverview)], at: rest)
    let third = seen(model, 3, at: rest)
    let point = CGPoint(x: third.midX, y: min(third.midY, 790))

    reduce(&model, [.gesture(.moveBegan(3, at: point)), .gesture(.moveEnded)], at: rest)

    #expect(model.focusedWindow == 3)
    #expect(!model.overviewShown)
  }
}

import CoreGraphics
import NorenCore
import Testing

@Suite struct WorldDragTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)

  /// Windows 1 and 2 side by side on a 1200 by 800 display, settled.
  func twoWindows() -> Model {
    let reduce = WorldReduceTests()
    var model = reduce.world()
    _ = model.reduce(reduce.appear(1), at: 1, config: config)
    _ = model.reduce(reduce.appear(2), at: 1, config: config)
    model.layout.advance(to: 10)
    return model
  }

  func target(_ model: Model, _ window: WindowID) -> CGRect {
    model.layout.placements(at: 10).first { $0.window == window }!.target
  }

  func columns(_ model: Model) -> [WindowID] {
    model.layout.displays[0].workspaces[0].windows
  }

  /// The window server moving `window` to `frame`.
  func moved(_ window: WindowID, to frame: CGRect) -> Event {
    .observed(WindowFact(window: window, kind: .moved, frame: frame))
  }

  @Test func `a window the window server moves under a press on its title bar is dragged`() {
    var model = twoWindows()
    let shown = target(model, 1)
    _ = model.reduce(
      .gesture(.pressed(at: CGPoint(x: shown.midX, y: shown.minY + 5))), at: 10, config: config)

    _ = model.reduce(moved(1, to: shown.offsetBy(dx: 30, dy: 0)), at: 10.1, config: config)

    #expect(model.layout.movingWindow == 1)
    #expect(
      model.layout.placements(at: 10.1).first { $0.window == 1 }?.frame.minX == shown.minX + 30)
  }

  @Test func `a window dragged by its title bar is left to the window server until let go`() {
    var model = twoWindows()
    let shown = target(model, 1)
    _ = model.reduce(
      .gesture(.pressed(at: CGPoint(x: shown.midX, y: shown.minY + 5))), at: 10, config: config)
    _ = model.reduce(moved(1, to: shown.offsetBy(dx: 30, dy: 0)), at: 10.1, config: config)

    let held = model.shown(at: 10.1)[1]
    _ = model.reduce(.gesture(.released), at: 10.2, config: config)

    #expect(held == Shown(frame: nil, visible: true))
    #expect(model.shown(at: 20)[1]?.frame != nil)
  }

  @Test func `a title bar dragged across the other window and let go swaps them`() {
    var model = twoWindows()
    let shown = target(model, 1)
    _ = model.reduce(
      .gesture(.pressed(at: CGPoint(x: shown.midX, y: shown.minY + 5))), at: 10, config: config)
    _ = model.reduce(moved(1, to: shown.offsetBy(dx: 30, dy: 0)), at: 10.1, config: config)
    // The pointer ends halfway down the right of window 2, at x 1150
    let end = shown.offsetBy(dx: 1150 - shown.midX, dy: shown.height / 2 - 5)
    _ = model.reduce(moved(1, to: end), at: 10.2, config: config)

    _ = model.reduce(.gesture(.released), at: 10.3, config: config)

    #expect(columns(model) == [2, 1])
    #expect(model.layout.movingWindow == nil)
  }

  @Test func `a title bar drag the window server stops reporting lands where the pointer goes`() {
    var model = twoWindows()
    let shown = target(model, 1)
    _ = model.reduce(
      .gesture(.pressed(at: CGPoint(x: shown.midX, y: shown.minY + 5))), at: 10, config: config)
    _ = model.reduce(moved(1, to: shown.offsetBy(dx: 30, dy: 0)), at: 10.1, config: config)

    // Only the pointer from here: halfway down the right of window 2, at x 1150
    _ = model.reduce(
      .gesture(.moveTracked(to: CGPoint(x: 1150, y: shown.midY), time: 10.2)), at: 10.2,
      config: config)
    _ = model.reduce(.gesture(.released), at: 10.3, config: config)

    #expect(columns(model) == [2, 1])
  }

  @Test func `a finger dragging a title bar drags the window`() {
    var model = twoWindows()
    let shown = target(model, 2)
    _ = model.reduce(.gesture(.pressed(at: nil)), at: 10, config: config)

    _ = model.reduce(moved(2, to: shown.offsetBy(dx: -30, dy: 10)), at: 10.1, config: config)

    #expect(model.layout.movingWindow == 2)
  }

  @Test func `a window the app moves with nothing pressed is not dragged`() {
    var model = twoWindows()
    let shown = target(model, 1)

    _ = model.reduce(moved(1, to: shown.offsetBy(dx: 30, dy: 0)), at: 10.1, config: config)

    #expect(model.layout.movingWindow == nil)
  }

  @Test func `a window whose left edge is dragged under a press is resized, not dragged`() {
    var model = twoWindows()
    let shown = target(model, 2)
    _ = model.reduce(
      .gesture(.pressed(at: CGPoint(x: shown.minX + 1, y: shown.midY))), at: 10, config: config)

    let wider = CGRect(
      x: shown.minX - 30, y: shown.minY, width: shown.width + 30, height: shown.height)
    _ = model.reduce(moved(2, to: wider), at: 10.1, config: config)

    #expect(model.layout.movingWindow == nil)
  }

  @Test func `a press on one window does not drag another the app moves meanwhile`() {
    var model = twoWindows()
    let pressed = target(model, 2)
    _ = model.reduce(
      .gesture(.pressed(at: CGPoint(x: pressed.midX, y: pressed.minY + 5))), at: 10,
      config: config)

    _ = model.reduce(
      moved(1, to: target(model, 1).offsetBy(dx: 30, dy: 0)), at: 10.1, config: config)

    #expect(model.layout.movingWindow == nil)
  }
}

import CoreGraphics
import NorenCore
import Testing

/// The middle-button drag and the double click on an edge, through the World
@Suite struct WorldPointerTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)

  /// Windows 1 and 2 side by side on a 1200 by 800 display, settled.
  func twoWindows() -> Model {
    WorldDragTests().twoWindows()
  }

  func frame(_ model: Model, _ window: WindowID, at time: Double) -> CGRect {
    model.layout.placements(at: time).first { $0.window == window }!.frame
  }

  func column(_ model: Model, _ index: Int) -> Column {
    model.layout.displays[0].workspaces[0].columns[index]
  }

  /// The pointer pressed at `from` and moved through `points`, a hundredth of a second apart,
  /// from time 10
  func drag(_ model: inout Model, from start: CGPoint, through points: [CGPoint]) -> PointerSwipe {
    var swipe = PointerSwipe(at: start, on: model.layout.displays[0])
    for (index, point) in points.enumerated() {
      let time = 10 + Double(index + 1) / 100
      for gesture in swipe.follow(to: point, time: time) {
        _ = model.reduce(.gesture(gesture), at: time, config: config)
      }
    }
    return swipe
  }

  @Test func `the view follows a middle drag sideways point for point`() {
    var model = twoWindows()
    let before = frame(model, 1, at: 10)

    _ = drag(
      &model, from: CGPoint(x: 600, y: 400),
      through: [CGPoint(x: 560, y: 402), CGPoint(x: 500, y: 405)])

    #expect(frame(model, 1, at: 10.02).minX == before.minX - 100)
  }

  @Test func `a middle drag that stays within a few points makes no gesture`() {
    var swipe = PointerSwipe(at: CGPoint(x: 600, y: 400), on: twoWindows().layout.displays[0])

    let gestures = swipe.follow(to: CGPoint(x: 605, y: 404), time: 10.01) + swipe.end()

    #expect(gestures.isEmpty)
  }

  @Test func `a middle drag up most of a display and let go shows the workspace below`() {
    var model = twoWindows()

    let swipe = drag(
      &model, from: CGPoint(x: 600, y: 700),
      through: [CGPoint(x: 600, y: 500), CGPoint(x: 600, y: 100)])
    for gesture in swipe.end() { _ = model.reduce(.gesture(gesture), at: 10.03, config: config) }

    #expect(model.layout.displays[0].activeWorkspace == 1)
  }

  @Test func `a side edge pressed twice quickly toggles the column's full width`() {
    var model = twoWindows()

    for time in [10, 10.3] {
      _ = model.reduce(.gesture(.resizeBegan(1, edges: .right)), at: time, config: config)
      _ = model.reduce(.gesture(.resizeEnded), at: time + 0.05, config: config)
    }

    #expect(column(model, 0).isFullWidth)
    #expect(model.layout.focusedWindow == 1)
  }

  @Test func `a side edge pressed twice slowly is two drags`() {
    var model = twoWindows()

    for time in [10, 10.5] {
      _ = model.reduce(.gesture(.resizeBegan(1, edges: .right)), at: time, config: config)
      _ = model.reduce(.gesture(.resizeEnded), at: time + 0.05, config: config)
    }

    #expect(!column(model, 0).isFullWidth)
  }

  @Test func `a bottom edge pressed twice quickly gives the window an automatic height again`() {
    var model = twoWindows()
    _ = model.reduce(.command(.layout(.consumeOrExpel(.left))), at: 10, config: config)
    _ = model.reduce(.command(.layout(.setHeight(.fixed(200)))), at: 10, config: config)
    model.layout.advance(to: 20)

    for time in [20, 20.2] {
      _ = model.reduce(.gesture(.resizeBegan(2, edges: .bottom)), at: time, config: config)
      _ = model.reduce(.gesture(.resizeEnded), at: time + 0.05, config: config)
    }
    model.layout.advance(to: 30)

    // The two tiles share the column alike again
    #expect(frame(model, 1, at: 30).height == frame(model, 2, at: 30).height)
  }

  @Test func `maximize-column toggles back to the width the column had`() {
    var model = twoWindows()
    let before = frame(model, 2, at: 10).width
    let maximize = Command(action: ["maximize-column"], in: model)!

    _ = model.reduce(.command(maximize), at: 10, config: config)
    let full = model.layout.placements(at: 10).first { $0.window == 2 }!.target.width
    _ = model.reduce(.command(maximize), at: 10, config: config)

    #expect(full == 1168)
    #expect(model.layout.placements(at: 10).first { $0.window == 2 }!.target.width == before)
  }
}

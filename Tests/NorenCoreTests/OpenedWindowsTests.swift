import CoreGraphics
import NorenCore
import Testing

@Suite struct OpenedWindowsTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)

  func world() -> Model {
    var model = Model(config: config)
    let frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    _ = model.reduce(
      .displays([DisplayFacts(id: DisplayID("built-in"), number: 1, frame: frame, workArea: frame)]
      ),
      at: 0, config: config)
    return model
  }

  func open(_ id: WindowID, in model: inout Model, created: Bool) {
    if created {
      _ = model.reduce(
        .observed(WindowFact(window: id, kind: .created, frame: .zero)), at: 1, config: config)
    }
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: id, pid: 10, bundleID: "app", appName: "App", title: "\(id)", kind: .tile,
          frame: CGRect(x: 0, y: 0, width: 300, height: 300))),
      at: 1, config: config)
  }

  @Test func `a window found already open is never handed out`() {
    var model = world()
    var opened = OpenedWindows()
    open(1, in: &model, created: false)

    #expect(opened.take(from: model) == [])
  }

  @Test func `each opened window is handed out once`() {
    var model = world()
    var opened = OpenedWindows()
    open(1, in: &model, created: true)

    let first = opened.take(from: model)
    open(2, in: &model, created: true)
    let second = opened.take(from: model)

    #expect(first == [1])
    #expect(second == [2])
  }
}

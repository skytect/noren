import CoreGraphics
import NorenCore
import Testing

@Suite struct RequestCommandTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)

  /// One display with one window: its workspace on top, the empty one below
  func world() -> Model {
    var model = Model(config: config)
    let frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    _ = model.reduce(
      .displays([DisplayFacts(id: DisplayID("d"), number: 1, frame: frame, workArea: frame)]),
      at: 0, config: config)
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 1, pid: 1, bundleID: nil, appName: "A", title: "", kind: .tile, frame: frame)),
      at: 0, config: config)
    return model
  }

  @Test func `stepping forward goes to the workspace below, and carries the window when asked`() {
    let model = world()

    #expect(
      Command(.stepWorkspace(forward: true, carrying: false), in: model)
        == .layout(.focusWorkspace(1)))
    #expect(
      Command(.stepWorkspace(forward: true, carrying: true), in: model)
        == .layout(.moveTo(display: 0, workspace: 1, .window)))
  }

  @Test func `stepping back from the top workspace asks nothing`() {
    #expect(Command(.stepWorkspace(forward: false, carrying: false), in: world()) == nil)
  }

  @Test func `special, pin and overview become the World's commands, hints stay a part's`() {
    let model = world()

    #expect(Command(.toggleSpecial, in: model) == .toggleSpecial)
    #expect(Command(.sendToSpecial, in: model) == .moveToSpecial(nil))
    #expect(Command(.togglePin, in: model) == .toggleSticky(nil))
    #expect(Command(.toggleHints, in: model) == nil)
  }
}

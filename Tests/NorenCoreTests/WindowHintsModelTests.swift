import CoreGraphics
import NorenCore
import Testing

/// Which windows get a letter in niri mode.
@Suite struct WindowHintsModelTests {
  /// Two tiles on the shown workspace of `top` (gaps 10, half-width columns 490 wide), a third
  /// moved to the workspace below, and a window floating over the shown one.
  func model() -> Model {
    var layout = layout([.open(1), .open(2), .open(3)])
    layout.apply(.moveTo(display: 0, workspace: 1, .window), at: 0)
    layout.apply(.focusWorkspace(0), at: 0)
    let floating = CGRect(x: 300, y: 200, width: 400, height: 300)
    layout.apply(.open(4, float: floating.size), at: 0)
    layout.apply(.observe(4, frame: floating), at: 0)
    layout.advance(to: rest)
    var model = Model(layout: layout)
    for id: WindowID in [1, 2, 3, 4] {
      model.windows[id] = Window(id: id, pid: 1, bundleID: nil, appName: "app", title: "")
    }
    return model
  }

  @Test func `the shown workspace's tiles and floating windows get letters, others none`() {
    let ids = WindowHints.windows(in: model(), at: rest).map(\.id)

    #expect(Set(ids) == [1, 2, 4])
  }

  @Test func `a floating window is lettered where the window server has it`() {
    let floating = WindowHints.windows(in: model(), at: rest).first { $0.id == 4 }

    #expect(floating?.frame == CGRect(x: 300, y: 200, width: 400, height: 300))
  }

  @Test func `a window in the special workspace gets no letter`() {
    var model = model()
    model.windows[4]?.special = true

    #expect(!WindowHints.windows(in: model, at: rest).map(\.id).contains(4))
  }
}

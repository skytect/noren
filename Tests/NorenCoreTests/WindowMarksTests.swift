import CoreGraphics
import NorenCore
import Testing

/// A restart of noren keeps what each window carried besides its place (WindowMarks).
@Suite struct WindowMarksTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)
  let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)

  /// A model restarted with `marks`, a display, and windows 1 and 2 appearing
  func restarted(with marks: [WindowID: WindowMarks]) -> Model {
    var model = Model(config: config, marks: marks)
    _ = model.reduce(
      .displays([DisplayFacts(id: DisplayID("d"), number: 1, frame: screen, workArea: screen)]),
      at: 0, config: config)
    for id: WindowID in [1, 2] {
      _ = model.reduce(
        .windowAppeared(
          WindowFacts(
            id: id, pid: 1, bundleID: nil, appName: "A", title: "", kind: .tile,
            frame: CGRect(x: 0, y: 0, width: 300, height: 300))), at: 0, config: config)
    }
    return model
  }

  @Test func `a window special before a restart is special after it, in no column`() {
    let model = restarted(with: [1: WindowMarks(special: true)])

    #expect(model.windows[1]?.special == true)
    #expect(model.layout.workspace(of: 1) == nil)
    #expect(model.layout.workspace(of: 2) != nil)
  }

  @Test func `a terminal swallowed before a restart stays hidden, whichever appears first`() {
    let model = restarted(with: [2: WindowMarks(swallowed: 1)])

    #expect(model.windows[2]?.swallowed == 1)
    #expect(model.layout.workspace(of: 1) == nil)
    #expect(model.layout.workspace(of: 2) != nil)
  }

  @Test func `marks of windows not seen yet are kept for the next restart`() {
    let model = restarted(with: [9: WindowMarks(sticky: true), 1: WindowMarks(special: true)])

    #expect(model.marks == [9: WindowMarks(sticky: true), 1: WindowMarks(special: true)])
  }
}

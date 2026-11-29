import CoreGraphics
import NorenCore
import Testing

/// niri's recent windows (niri 0e0d706c docs/wiki/Configuration:-Recent-Windows.md): the order
/// focus went in, and the switcher over it.
@Suite struct RecentWindowsTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)

  /// Windows 1, 2 and 3 opened in turn, each a column and focused as it opens, at 1, 2 and 3
  /// seconds; 2 is another app's
  func threeWindows() -> Model {
    var model = Model(config: config)
    let frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    _ = model.reduce(
      .displays([DisplayFacts(id: DisplayID("built-in"), number: 1, frame: frame, workArea: frame)]
      ), at: 0, config: config)
    for id: WindowID in [1, 2, 3] {
      _ = model.reduce(
        .windowAppeared(
          WindowFacts(
            id: id, pid: id == 2 ? 20 : 10, bundleID: id == 2 ? "other" : "app",
            appName: "App", title: "\(id)", kind: .tile,
            frame: CGRect(x: 0, y: 0, width: 300, height: 300))), at: Double(id), config: config)
    }
    return model
  }

  func send(_ command: Command, to model: inout Model, at time: Double) {
    _ = model.reduce(.command(command), at: time, config: config)
  }

  @Test func `the previous window skips the ones focus only passed through`() {
    var model = threeWindows()
    send(.layout(.focus(.left)), to: &model, at: 10)
    send(.layout(.focus(.left)), to: &model, at: 10.1)

    send(.focusPreviousWindow(sameApp: false), to: &model, at: 20)

    #expect(model.focusedWindow == 3)
  }

  @Test
  func `the switcher picks the window before the focused one and moves focus only on confirming`() {
    var model = threeWindows()

    send(.switcher(.step(forward: true, sameApp: false)), to: &model, at: 10)
    send(.switcher(.step(forward: true, sameApp: false)), to: &model, at: 10.2)

    #expect(model.switcher?.windows == [3, 2, 1])
    #expect(model.switcher?.pick == 1)
    #expect(model.focusedWindow == 3)

    send(.switcher(.confirm), to: &model, at: 11)

    #expect(model.focusedWindow == 1)
    #expect(model.switcher == nil)
  }

  @Test func `cancelling the switcher leaves focus where it was`() {
    var model = threeWindows()
    send(.switcher(.step(forward: false, sameApp: false)), to: &model, at: 10)

    send(.switcher(.cancel), to: &model, at: 11)

    #expect(model.focusedWindow == 3)
    #expect(model.switcher == nil)
  }

  @Test func `the switcher filtered to the app lists only its windows`() {
    var model = threeWindows()

    send(.switcher(.step(forward: true, sameApp: true)), to: &model, at: 10)

    #expect(model.switcher?.windows == [3, 1])
    #expect(model.switcher?.pick == 1)
  }

  @Test func `a window that closes leaves the open switcher`() {
    var model = threeWindows()
    send(.switcher(.step(forward: true, sameApp: false)), to: &model, at: 10)

    _ = model.reduce(.appTerminated(pid: 20), at: 11, config: config)

    #expect(model.switcher?.windows == [3, 1])
    #expect(model.switcher?.pick == 1)
  }
}

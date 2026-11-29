import CoreGraphics
import NorenCore
import Testing

@Suite struct ActionsTests {
  /// Nothing on screen: actions that need no window still name their commands
  let empty = Model(config: WorldConfig())

  /// One window, in a column 500 points wide on a 1200 by 800 display
  func oneWindow() -> Model {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion, newColumnWidth: .fixed(500))
    var model = Model(config: config)
    let frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    _ = model.reduce(
      .displays([DisplayFacts(id: DisplayID("built-in"), number: 1, frame: frame, workArea: frame)]
      ),
      at: 0, config: config)
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 1, pid: 10, bundleID: "app", appName: "App", title: "one", kind: .tile,
          frame: CGRect(x: 0, y: 0, width: 300, height: 300))), at: 1, config: config)
    return model
  }

  /// One window on the laptop's screen, with an iPad to its right
  func laptopAndIPad() -> Model {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion)
    var model = Model(config: config)
    let laptop = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let iPad = CGRect(x: 1200, y: 0, width: 1000, height: 700)
    _ = model.reduce(
      .displays([
        DisplayFacts(
          id: DisplayID("Built-in Retina Display 1"), number: 1, frame: laptop, workArea: laptop),
        DisplayFacts(id: DisplayID("Sidecar Display 2"), number: 2, frame: iPad, workArea: iPad),
      ]), at: 0, config: config)
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 1, pid: 10, bundleID: "app", appName: "App", title: "one", kind: .tile,
          frame: CGRect(x: 0, y: 0, width: 300, height: 300))), at: 1, config: config)
    return model
  }

  @Test func `past the last column, focus and moves go on to the display that way`() {
    let model = laptopAndIPad()

    #expect(
      Command(action: ["focus-column-or-monitor-right"], in: model)
        == .layout(.focusDisplay(1)))
    #expect(
      Command(action: ["move-column-right-or-to-monitor-right"], in: model)
        == .layout(.moveTo(display: 1, workspace: nil, .column)))
  }

  @Test func `with no display that way, focus and moves stay within the workspaces`() {
    let model = laptopAndIPad()

    #expect(Command(action: ["focus-column-or-monitor-left"], in: model) == .layout(.focus(.left)))
    #expect(
      Command(action: ["move-window-up-or-to-workspace-up-or-to-monitor-up"], in: model)
        == .layout(.move(.up)))
  }

  @Test func `a workspace number with a display name picks that display's workspace`() {
    let model = laptopAndIPad()
    let iPadsFirst = model.layout.displays[1].workspaces[0].id

    #expect(
      Command(action: ["focus-workspace", "1", "sidecar"], in: model) == .focusWorkspace(iPadsFirst)
    )
    #expect(
      Command(action: ["move-column-to-workspace", "1", "sidecar"], in: model)
        == .layout(.moveTo(display: 1, workspace: 0, .column)))
    #expect(Command(action: ["focus-workspace", "1", "projector"], in: model) == nil)
  }

  @Test func `stepping up from the top workspace does nothing`() {
    #expect(Command(action: ["focus-workspace-up"], in: oneWindow()) == nil)
    #expect(
      Command(action: ["focus-workspace-down"], in: oneWindow()) == .layout(.focusWorkspace(1)))
  }

  /// `oneWindow` with a second window, focused, in a column right of the first
  func twoColumns() -> Model {
    var model = oneWindow()
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 2, pid: 10, bundleID: "app", appName: "App", title: "two", kind: .tile,
          frame: CGRect(x: 0, y: 0, width: 300, height: 300))), at: 2,
      config: WorldConfig(layout: LayoutOptions().withoutMotion, newColumnWidth: .fixed(500)))
    return model
  }

  @Test func `the first and last column are focused and moved to`() {
    let model = twoColumns()

    #expect(Command(action: ["focus-column-first"], in: model) == .layout(.focusColumn(0)))
    #expect(Command(action: ["focus-column-last"], in: model) == .layout(.focusColumn(.max)))
    #expect(Command(action: ["move-column-to-first"], in: model) == .layout(.moveColumn(by: -1)))
    #expect(Command(action: ["move-column-to-last"], in: model) == .layout(.moveColumn(by: 0)))
  }

  @Test func `the monitor actions take a direction, the next or previous in turn, or a name`() {
    let model = laptopAndIPad()

    #expect(Command(action: ["focus-monitor-next"], in: model) == .layout(.focusDisplay(1)))
    // Two displays: the previous wraps round to the same
    #expect(Command(action: ["focus-monitor-previous"], in: model) == .layout(.focusDisplay(1)))
    #expect(
      Command(action: ["move-workspace-to-monitor", "sidecar"], in: model)
        == .layout(.moveWorkspaceToDisplay(1)))
    #expect(
      Command(action: ["move-window-to-monitor-right"], in: model)
        == .layout(.moveTo(display: 1, workspace: nil, .window)))
    #expect(Command(action: ["focus-monitor", "projector"], in: model) == nil)
  }

  @Test func `within a column, focus stops at the bottom or wraps to the top`() {
    var model = twoColumns()
    _ = model.reduce(
      .command(.layout(.consumeOrExpel(.left))), at: 3,
      config: WorldConfig(layout: LayoutOptions().withoutMotion, newColumnWidth: .fixed(500)))

    #expect(Command(action: ["focus-window-down"], in: model) == nil)
    #expect(Command(action: ["focus-window-up"], in: model) == .layout(.focusTile(0)))
    #expect(Command(action: ["focus-window-down-or-top"], in: model) == .layout(.focusTile(0)))
    #expect(
      Command(action: ["focus-window-down-or-column-right"], in: model) == .layout(.focus(.right)))
  }

  @Test func `a window is focused by its id`() {
    let model = twoColumns()

    #expect(Command(action: ["focus-window", "2"], in: model) == .focusWindow(2))
    #expect(Command(action: ["focus-window", "two"], in: model) == nil)
  }

  @Test func `a column width is set as a share, in points, or by a step from where it is`() {
    let model = oneWindow()

    #expect(
      Command(action: ["set-column-width", "50%"], in: model)
        == .layout(.setWidth(.proportion(0.5))))
    #expect(
      Command(action: ["set-column-width", "800"], in: model) == .layout(.setWidth(.fixed(800))))
    // 10% of the 1200-point display on the 500-point column
    #expect(
      Command(action: ["set-column-width", "+10%"], in: model) == .layout(.setWidth(.fixed(620))))
    #expect(
      Command(action: ["set-column-width", "-50"], in: model) == .layout(.setWidth(.fixed(450))))
    #expect(Command(action: ["set-column-width", "half"], in: model) == nil)
  }

  @Test func `a window height is set as a share of the display or in points`() {
    let model = oneWindow()

    #expect(
      Command(action: ["set-window-height", "50%"], in: model) == .layout(.setHeight(.fixed(400))))
    #expect(
      Command(action: ["set-window-height", "300"], in: model) == .layout(.setHeight(.fixed(300))))
  }

  @Test func `a window moved to another display's workspace takes focus with it`() {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion)
    var model = laptopAndIPad()
    let iPadsFirst = model.layout.displays[1].workspaces[0].id
    let command = Command(action: ["move-column-to-workspace", "1", "sidecar"], in: model)!

    _ = model.reduce(.command(command), at: 2, config: config)

    #expect(model.layout.focusedDisplay == 1)
    #expect(model.layout.focusedWindow == 1)
    #expect(model.layout.displays[1].workspaces.first { $0.id == iPadsFirst }?.windows == [1])
  }

  @Test func `a workspace moved up keeps its windows and stays shown`() {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion, newColumnWidth: .fixed(500))
    var model = oneWindow()
    _ = model.reduce(
      .command(.layout(.moveTo(display: 0, workspace: 1, .window))), at: 2, config: config)

    _ = model.reduce(
      .command(Command(action: ["move-workspace-up"], in: model)!), at: 3, config: config)

    let display = model.layout.displays[0]
    #expect(display.activeWorkspace == 0)
    #expect(display.workspaces[0].windows == [1])
  }

  @Test func `niri's action names name the engine's commands`() {
    #expect(Command(action: ["focus-column-left"], in: empty) == .layout(.focus(.left)))
    #expect(
      Command(action: ["focus-window-or-workspace-down"], in: empty) == .layout(.focus(.down)))
    #expect(
      Command(action: ["switch-preset-column-width-back"], in: empty)
        == .layout(.cycleWidth(forward: false)))
    #expect(Command(action: ["close-window"], in: empty) == .closeWindow(nil))
  }

  @Test func `workspaces count from 1, as in niri`() {
    #expect(Command(action: ["focus-workspace", "1"], in: empty) == .layout(.focusWorkspace(0)))
    #expect(
      Command(action: ["move-column-to-workspace", "9"], in: empty)
        == .layout(.moveTo(display: 0, workspace: 8, .column)))
  }

  @Test(arguments: [
    ["focus-workspace", "0"], ["focus-workspace", "two"], ["focus-workspace"],
    ["focus-column-left", "1"], ["focus-column-sideways"], [],
  ])
  func `words that name no action, or give it the wrong argument, are none`(_ words: [String]) {
    #expect(Command(action: words, in: empty) == nil)
  }

  @Test func `the resize keys widen and narrow the focused column from its width`() {
    let model = oneWindow()

    #expect(Command(action: ["resize", "right"], in: model) == .layout(.setWidth(.fixed(520))))
    #expect(
      Command(action: ["resize", "left", "100"], in: model) == .layout(.setWidth(.fixed(400))))
  }

  @Test func `a resize with nothing focused does nothing`() {
    #expect(Command(action: ["resize", "right"], in: empty) == nil)
    #expect(Command.isAction("resize"))
  }

  @Test func `a mode is changed to by its name`() {
    #expect(Command(action: ["mode", "passthrough"], in: empty) == .setMode("passthrough"))
  }
}

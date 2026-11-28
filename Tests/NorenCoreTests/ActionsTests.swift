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
        == .layout(.focusDisplay(.right)))
    #expect(
      Command(action: ["move-column-right-or-to-monitor-right"], in: model)
        == .layout(.moveToDisplay(.right)))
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
        == .moveWindowToWorkspace(1, iPadsFirst))
    #expect(Command(action: ["focus-workspace", "1", "projector"], in: model) == nil)
  }

  @Test func `stepping up from the top workspace does nothing`() {
    #expect(Command(action: ["focus-workspace-up"], in: oneWindow()) == nil)
    #expect(
      Command(action: ["focus-workspace-down"], in: oneWindow()) == .layout(.focusWorkspace(1)))
  }

  @Test func `niri's action names name the engine's commands`() {
    #expect(Command(action: ["focus-column-left"], in: empty) == .layout(.focus(.left)))
    #expect(
      Command(action: ["focus-window-or-workspace-down"], in: empty) == .layout(.focus(.down)))
    #expect(
      Command(action: ["move-column-to-monitor-up"], in: empty) == .layout(.moveToDisplay(.up)))
    #expect(
      Command(action: ["switch-preset-column-width-back"], in: empty)
        == .layout(.cycleWidth(forward: false)))
    #expect(Command(action: ["close-window"], in: empty) == .closeWindow(nil))
  }

  @Test func `workspaces count from 1, as in niri`() {
    #expect(Command(action: ["focus-workspace", "1"], in: empty) == .layout(.focusWorkspace(0)))
    #expect(
      Command(action: ["move-column-to-workspace", "9"], in: empty) == .layout(.moveToWorkspace(8)))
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

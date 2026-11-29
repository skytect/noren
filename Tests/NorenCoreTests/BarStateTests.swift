import CoreGraphics
import NorenCore
import Testing

/// The bar, read from the model.
@Suite struct BarStateTests {
  /// The top display holds the named workspace "chat" (empty), then a workspace with a tiled
  /// terminal (shown), then the empty one at the bottom; the bottom display shows its empty one.
  let model: Model
  let keys: [String]

  init() {
    let named = DisplaySpec(
      id: top.id, frame: top.frame, workArea: top.workArea, namedWorkspaces: ["chat"])
    var layout = layout([.open(1)], displays: [named, bottom])
    layout.apply(.move(.down), at: 0)
    layout.advance(to: rest)
    var model = Model(layout: layout)
    model.windows[1] = Window(
      id: 1, pid: 10, bundleID: "com.example.terminal", appName: "Terminal", title: "zsh",
      kind: .tile)
    model.focusedWindow = 1
    self.model = model
    keys = layout.displays[0].workspaces.map { String($0.id.raw) }
  }

  var state: BarState { BarState(model: model, screens: [top.id: 0, bottom.id: 1]) }

  @Test func `a display showing a fullscreen column is marked so its bar steps aside`() {
    var model = model
    model.layout.apply(.toggleFullscreen, at: rest)

    let state = BarState(model: model, screens: [top.id: 0, bottom.id: 1])

    #expect(self.state.fullscreenScreens.isEmpty)
    #expect(state.fullscreenScreens == [0])
  }

  @Test func `a display's chips are its workspaces top first, without the empty one at the bottom`()
  {
    #expect(state.chips[0] == [keys[0], keys[1]])
  }

  @Test func `the empty workspace at the bottom has a chip while it is shown`() {
    #expect(state.chips[1]?.count == 1)
  }

  @Test func `a named workspace shows its name and the others their place on the display`() {
    #expect(state.labels[keys[0]] == "chat")
    #expect(state.labels[keys[1]] == "2")
  }

  @Test func `only the display showing tiled windows is busy`() {
    #expect(state.busyScreens == [0])
  }

  @Test func `a workspace's chip carries the apps of its windows`() {
    #expect(state.apps[keys[1]] == [.bundle("com.example.terminal")])
  }

  @Test func `the focused window names the bar's app and title`() {
    #expect(
      state.focused
        == FocusedApp(key: .bundle("com.example.terminal"), name: "Terminal", title: "zsh"))
  }

  @Test func `a display with no screen has no bar`() {
    let state = BarState(model: model, screens: [top.id: 0])

    #expect(state.chips[1] == nil)
  }

  @Test func `a window in the special workspace adds no app to a chip`() {
    var model = model
    model.windows[1]?.special = true

    let state = BarState(model: model, screens: [top.id: 0, bottom.id: 1])

    #expect(state.apps[keys[1]] == nil)
  }

  @Test func `stepping goes to the neighbouring chip`() {
    #expect(state.workspace(steppingBy: -1, onScreen: 0) == keys[0])
  }

  @Test func `stepping stops at the ends`() {
    #expect(state.workspace(steppingBy: 1, onScreen: 0) == nil)
  }
}

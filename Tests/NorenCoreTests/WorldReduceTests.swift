import CoreGraphics
import NorenCore
import Testing

@Suite struct WorldReduceTests {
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

  func appear(_ id: WindowID, _ kind: WindowKind = .tile, pid: Int32 = 10) -> Event {
    .windowAppeared(
      WindowFacts(
        id: id, pid: pid, bundleID: "app", appName: "App", title: "\(id)", kind: kind,
        frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
  }

  func sizes(_ effects: [Effect]) -> [WindowID] {
    effects.compactMap {
      if case .setSize(let window, _, _, _) = $0 { window } else { nil }
    }
  }

  /// A laptop with a monitor above it, as the window server places them
  func laptopUnderMonitor() -> Model {
    var model = Model(config: config)
    let laptop = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let monitor = CGRect(x: 0, y: -1080, width: 1920, height: 1080)
    _ = model.reduce(
      .displays([
        DisplayFacts(id: DisplayID("laptop"), number: 1, frame: laptop, workArea: laptop),
        DisplayFacts(id: DisplayID("monitor"), number: 2, frame: monitor, workArea: monitor),
      ]), at: 0, config: config)
    return model
  }

  func appear(_ id: WindowID, at frame: CGRect) -> Event {
    .windowAppeared(
      WindowFacts(
        id: id, pid: 10, bundleID: "app", appName: "App", title: "\(id)", kind: .tile,
        frame: frame))
  }

  @Test func `a window found open on the monitor stays on the monitor`() {
    var model = laptopUnderMonitor()

    _ = model.reduce(
      appear(1, at: CGRect(x: 100, y: -900, width: 600, height: 400)), at: 1, config: config)

    #expect(model.layout.workspace(of: 1) == model.layout.displays[1].workspaces[0].id)
  }

  @Test func `a window the person opens goes to the focused display wherever it starts`() {
    var model = laptopUnderMonitor()

    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .created, frame: .zero)), at: 1, config: config)
    _ = model.reduce(
      appear(1, at: CGRect(x: 100, y: -900, width: 600, height: 400)), at: 2, config: config)

    #expect(model.layout.workspace(of: 1) == model.layout.displays[0].workspaces[0].id)
  }

  @Test func `a window found open off every display goes to the focused display`() {
    var model = laptopUnderMonitor()

    _ = model.reduce(
      appear(1, at: CGRect(x: -20000, y: 70, width: 600, height: 400)), at: 1, config: config)

    #expect(model.layout.workspace(of: 1) == model.layout.displays[0].workspaces[0].id)
  }

  @Test func `a tiled window joins the layout focused and is asked for its size once`() {
    var model = world()

    let opened = model.reduce(appear(1), at: 1, config: config)
    let again = model.reduce(.windowRetitled(1, "renamed"), at: 2, config: config)

    #expect(model.isTiled(1))
    #expect(model.focusedWindow == 1)
    #expect(sizes(opened) == [1])
    #expect(sizes(again).isEmpty)
    #expect(model.windows[1]?.title == "renamed")
  }

  @Test func `a tile is sized from its tile's top-left when that is on its display`() {
    var model = world()

    let opened = model.reduce(appear(1), at: 1, config: config)

    let origins = opened.compactMap {
      if case .setSize(_, _, let from, _) = $0 { from } else { nil }
    }
    #expect(origins == [model.shown(at: 1)[1]?.frame?.origin].compactMap { $0 })
  }

  @Test func `a tile reaching past its display is sized from inside it, so macOS keeps its width`()
  {
    #expect(
      Model.sizingOrigin(
        CGRect(x: 900, y: 16, width: 800, height: 700),
        within: CGRect(x: 0, y: 0, width: 1200, height: 800)) == CGPoint(x: 400, y: 16))
    #expect(
      Model.sizingOrigin(
        CGRect(x: -500, y: 16, width: 800, height: 700),
        within: CGRect(x: 0, y: 0, width: 1200, height: 800)) == CGPoint(x: 0, y: 16))
  }

  @Test func `a tile on a workspace above the shown one is sized on its own display`() {
    #expect(
      Model.sizingOrigin(
        CGRect(x: 16, y: -864, width: 800, height: 700),
        within: CGRect(x: 0, y: 30, width: 1200, height: 770)) == CGPoint(x: 16, y: 30))
  }

  @Test func `a window the window server reports gone leaves the layout`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)

    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .destroyed, frame: .zero)), at: 2, config: config)

    #expect(!model.isTiled(1))
    #expect(model.windows[1] == nil)
  }

  @Test func `focus noren moves is asked of the app, focus the app reports is not`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    _ = model.reduce(appear(2), at: 2, config: config)

    let moved = model.reduce(.command(.layout(.focus(.left))), at: 3, config: config)
    let reported = model.reduce(.appFocused(2), at: 4, config: config)

    #expect(moved.contains(.focus(1)))
    #expect(model.focusedWindow == 2)
    #expect(!reported.contains { if case .focus = $0 { true } else { false } })
  }

  @Test func `a floating window floats over the shown workspace and is not asked for a size`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    let shown = model.shownWorkspace

    let effects = model.reduce(appear(2, .float), at: 2, config: config)

    #expect(model.isFloating(2))
    #expect(model.layout.workspace(of: 2) == shown)
    #expect(model.focusedWindow == 2)
    #expect(!sizes(effects).contains(2))
  }

  @Test func `toggling floating takes a tile out of the layout and back in`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)

    _ = model.reduce(.command(.toggleFloating(1)), at: 2, config: config)
    let floated = model.isFloating(1) && !model.isTiled(1)
    _ = model.reduce(.command(.toggleFloating(1)), at: 3, config: config)

    #expect(floated)
    #expect(model.isTiled(1) && !model.isFloating(1))
  }

  @Test func `a swallowed terminal comes back when the window it opened closes`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    _ = model.reduce(appear(2), at: 2, config: config)

    _ = model.reduce(.command(.setSwallowed(child: 2, terminal: 1)), at: 3, config: config)
    let hidden = !model.isTiled(1)
    _ = model.reduce(
      .observed(WindowFact(window: 2, kind: .destroyed, frame: .zero)), at: 4, config: config)

    #expect(hidden)
    #expect(model.isTiled(1))
  }

  @Test func `a window dragged past its neighbour and let go lands after it, focused`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    _ = model.reduce(appear(2), at: 2, config: config)
    func x(_ window: WindowID) -> CGFloat {
      model.layout.placements(at: 9).first { $0.window == window }!.target.minX
    }
    let start = CGPoint(x: x(1) + 50, y: 400)

    var effects = model.reduce(.gesture(.moveBegan(1, at: start)), at: 4, config: config)
    effects += model.reduce(
      .gesture(.moveTracked(to: CGPoint(x: 1190, y: 400), time: 5)), at: 5, config: config)
    let lifted = model.layout.movingWindow == 1 && model.layout.insertHint(at: 5) != nil
    effects += model.reduce(.gesture(.moveEnded), at: 6, config: config)

    #expect(lifted)
    #expect(x(1) > x(2))
    #expect(effects.contains(.focus(1)))
  }

  @Test func `a window found before any display is known is placed once one is`() {
    var model = Model(config: config)
    _ = model.reduce(appear(1), at: 1, config: config)
    let frame = CGRect(x: 0, y: 0, width: 1200, height: 800)

    _ = model.reduce(
      .displays([DisplayFacts(id: DisplayID("built-in"), number: 1, frame: frame, workArea: frame)]
      ),
      at: 2, config: config)

    #expect(model.isTiled(1))
    #expect(model.shown(at: 2)[1]?.visible == true)
  }

  @Test func `an app quitting takes all its windows`() {
    var model = world()
    _ = model.reduce(appear(1, pid: 7), at: 1, config: config)
    _ = model.reduce(appear(2, .float, pid: 7), at: 2, config: config)
    _ = model.reduce(appear(3, pid: 8), at: 3, config: config)

    _ = model.reduce(.appTerminated(pid: 7), at: 4, config: config)

    #expect(Set(model.windows.keys) == [3])
    #expect(!model.isFloating(2))
  }

  @Test func `the revision moves only when something changed`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    let revision = model.revision

    _ = model.reduce(.windowRetitled(1, "1"), at: 2, config: config)
    let unchanged = model.revision
    _ = model.reduce(.windowRetitled(1, "new"), at: 3, config: config)

    #expect(unchanged == revision)
    #expect(model.revision == revision + 1)
  }

  @Test func `closing an app's last window quits it when it is one to quit, else closes it`() {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion, quitApps: ["chat"])
    var model = world()
    let chat = WindowFacts(
      id: 1, pid: 7, bundleID: "chat", appName: "Chat", title: "", kind: .tile,
      frame: CGRect(x: 0, y: 0, width: 300, height: 300))
    var second = chat
    second.id = 2
    _ = model.reduce(.windowAppeared(chat), at: 1, config: config)
    _ = model.reduce(.windowAppeared(second), at: 2, config: config)

    let notLast = model.reduce(.command(.closeWindow(2)), at: 3, config: config)
    _ = model.reduce(
      .observed(WindowFact(window: 2, kind: .destroyed, frame: .zero)), at: 4, config: config)
    let last = model.reduce(.command(.closeWindow(1)), at: 5, config: config)

    #expect(notLast.contains(.close(2)))
    #expect(last.contains(.quit(pid: 7)))
  }

  @Test func `the window server's front window takes focus before the app reports it`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    _ = model.reduce(appear(2), at: 2, config: config)

    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .front, frame: .zero)), at: 3, config: config)

    #expect(model.focusedWindow == 1)
  }

  @Test func `a window is opened only when the window server reported it created`() {
    var model = world()
    let created = Event.observed(WindowFact(window: 2, kind: .created, frame: .zero))

    _ = model.reduce(appear(1), at: 1, config: config)
    _ = model.reduce(created, at: 2, config: config)
    _ = model.reduce(appear(2), at: 3, config: config)

    #expect(model.windows[1]?.opened == false)
    #expect(model.windows[2]?.opened == true)
  }

  @Test func `a created fact after the window is found still marks it opened`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)

    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .created, frame: .zero)), at: 2, config: config)

    #expect(model.windows[1]?.opened == true)
  }

  @Test func `a window its app opens by itself goes to the app's workspace, the shown one staying`()
  {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion, placesWindows: true)
    var model = world()
    _ = model.reduce(appear(1, pid: 20), at: 1, config: config)
    let home = model.layout.workspace(of: 1)
    _ = model.reduce(.command(.layout(.focusWorkspace(1))), at: 2, config: config)
    let shown = model.layout.shownWorkspace(on: DisplayID("built-in"))

    _ = model.reduce(
      .observed(WindowFact(window: 2, kind: .created, frame: .zero)), at: 3, config: config)
    _ = model.reduce(appear(2, pid: 20), at: 3, config: config)

    #expect(model.layout.workspace(of: 2) == home)
    #expect(model.layout.shownWorkspace(on: DisplayID("built-in")) == shown)
    #expect(home != shown)
  }

  @Test func `a window the person opened stays on the workspace shown`() {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion, placesWindows: true)
    var model = world()
    _ = model.reduce(appear(1, pid: 20), at: 1, config: config)
    _ = model.reduce(.command(.layout(.focusWorkspace(1))), at: 2, config: config)
    let shown = model.layout.shownWorkspace(on: DisplayID("built-in"))
    let facts = WindowFacts(
      id: 2, pid: 20, bundleID: "app", appName: "App", title: "2", kind: .tile,
      frame: CGRect(x: 0, y: 0, width: 300, height: 300), personOpened: true)

    _ = model.reduce(
      .observed(WindowFact(window: 2, kind: .created, frame: .zero)), at: 3, config: config)
    _ = model.reduce(.windowAppeared(facts), at: 3, config: config)

    #expect(model.layout.workspace(of: 2) == shown)
  }

  @Test func `the app's own focus on a window placed out of sight is given back`() {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion, placesWindows: true)
    var model = world()
    _ = model.reduce(appear(1, pid: 20), at: 1, config: config)
    _ = model.reduce(.command(.layout(.focusWorkspace(1))), at: 2, config: config)
    _ = model.reduce(appear(3, pid: 30), at: 3, config: config)
    _ = model.reduce(
      .observed(WindowFact(window: 2, kind: .created, frame: .zero)), at: 4, config: config)
    _ = model.reduce(appear(2, pid: 20), at: 4, config: config)

    let effects = model.reduce(
      .observed(WindowFact(window: 2, kind: .front, frame: .zero)), at: 5, config: config)

    #expect(model.focusedWindow == 3)
    #expect(effects.contains(.focus(3)))
  }

  /// Window 1 on the first workspace; 2 and 3, of the same app, on the second, shown, 3 focused
  func twoWorkspaces() -> Model {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    _ = model.reduce(.command(.layout(.focusWorkspace(1))), at: 2, config: config)
    _ = model.reduce(appear(2), at: 3, config: config)
    _ = model.reduce(appear(3), at: 4, config: config)
    return model
  }

  @Test func `an app's fallback focus out of sight after a close keeps this workspace`() {
    var model = twoWorkspaces()
    let shown = model.layout.shownWorkspace(on: DisplayID("built-in"))

    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .front, frame: .zero)), at: 5, config: config)
    let closed = model.reduce(
      .observed(WindowFact(window: 3, kind: .destroyed, frame: .zero)), at: 5.25, config: config)
    _ = model.reduce(.clock, at: 6, config: config)

    #expect(model.layout.shownWorkspace(on: DisplayID("built-in")) == shown)
    #expect(model.focusedWindow == 2)
    #expect(closed.contains(.focus(2)))
  }

  @Test func `an app's focus on its window out of sight is followed when nothing closes`() {
    var model = twoWorkspaces()
    let home = model.layout.workspace(of: 1)

    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .front, frame: .zero)), at: 5, config: config)
    let waiting = model.focusedWindow
    _ = model.reduce(.clock, at: 5.5, config: config)

    #expect(waiting == 3)
    #expect(model.focusedWindow == 1)
    #expect(model.layout.shownWorkspace(on: DisplayID("built-in")) == home)
  }

  @Test func `a window seen where it was put is no new revision`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    let revision = model.revision
    let frame = model.shown(at: 1)[1]?.frame ?? .zero

    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .moved, frame: frame)), at: 2, config: config)

    #expect(model.revision == revision)
    #expect(model.windows[1]?.actual == frame)
  }

  @Test func `the app's last key window, brought forward as noren focuses another, waits`() {
    var model = twoWorkspaces()
    _ = model.reduce(.command(.layout(.focus(.left))), at: 5, config: config)

    _ = model.reduce(
      .observed(WindowFact(window: 3, kind: .front, frame: .zero)), at: 5.1, config: config)
    let meanwhile = model.focusedWindow
    _ = model.reduce(
      .observed(WindowFact(window: 2, kind: .front, frame: .zero)), at: 5.2, config: config)
    _ = model.reduce(
      .observed(WindowFact(window: 3, kind: .front, frame: .zero)), at: 6, config: config)

    #expect(meanwhile == 2)
    #expect(model.focusedWindow == 3)
  }

  @Test func `an echo of noren's own motion tells the layout nothing`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    let placed = model.shown(at: 1)[1]?.frame ?? .zero
    let revision = model.revision

    _ = model.reduce(
      .observed(
        WindowFact(window: 1, kind: .moved, frame: placed.offsetBy(dx: 30, dy: 0), echo: true)),
      at: 2, config: config)

    #expect(model.shown(at: 2)[1]?.frame == placed)
    #expect(model.revision == revision)
  }

  @Test func `a window a key asked its app for stays on the workspace shown, however late`() {
    let config = WorldConfig(layout: LayoutOptions().withoutMotion, placesWindows: true)
    var model = world()
    _ = model.reduce(appear(1, pid: 20), at: 1, config: config)
    _ = model.reduce(.command(.layout(.focusWorkspace(1))), at: 2, config: config)
    let shown = model.layout.shownWorkspace(on: DisplayID("built-in"))

    _ = model.reduce(.command(.expectWindow(app: "app")), at: 3, config: config)
    _ = model.reduce(
      .observed(WindowFact(window: 2, kind: .created, frame: .zero)), at: 7, config: config)
    _ = model.reduce(appear(2, pid: 20), at: 7, config: config)

    #expect(model.layout.workspace(of: 2) == shown)
  }

  @Test
  func `closing the focused window focuses its neighbour, not the window its app falls back to`() {
    var model = world()
    _ = model.reduce(appear(1, .float), at: 1, config: config)
    _ = model.reduce(appear(2), at: 2, config: config)
    _ = model.reduce(appear(3), at: 3, config: config)

    // macOS keys the app's next window first, and reports the close itself later
    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .front, frame: .zero)), at: 5, config: config)
    let closed = model.reduce(
      .observed(WindowFact(window: 3, kind: .destroyed, frame: .zero)), at: 5.3, config: config)

    #expect(model.focusedWindow == 2)
    #expect(closed.contains(.focus(2)))
  }

  @Test func `focus moving to an empty workspace takes keys away from every app`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)

    let effects = model.reduce(.command(.layout(.focusWorkspace(1))), at: 2, config: config)

    #expect(model.focusedWindow == nil)
    #expect(effects.contains(.unfocus))
  }

  @Test func `closing the last window of the shown workspace takes keys away from its app`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)

    let effects = model.reduce(
      .observed(WindowFact(window: 1, kind: .destroyed, frame: .zero)), at: 2, config: config)

    #expect(effects.contains(.unfocus))
  }

  @Test func `a window first read as floating tiles once it settles as a tile`() {
    var model = world()
    _ = model.reduce(appear(1, .float), at: 1, config: config)

    let effects = model.reduce(.windowClassified(1, .tile), at: 1.5, config: config)

    #expect(model.isTiled(1))
    #expect(model.windows[1]?.kind == .tile)
    #expect(sizes(effects) == [1])
  }

  @Test func `a tile the person floated stays floating when it settles as a tile`() {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    _ = model.reduce(.command(.toggleFloating(1)), at: 1.2, config: config)

    _ = model.reduce(.windowClassified(1, .tile), at: 1.5, config: config)

    #expect(model.isFloating(1))
  }

  @Test func `a size the app settles at teaches the tile's least size only for the latest ask`()
    throws
  {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    let first = try #require(model.requestedSizes[1])
    _ = model.reduce(.command(.layout(.setWidth(.proportion(1.0 / 3)))), at: 2, config: config)
    let latest = try #require(model.requestedSizes[1])
    let wide = CGSize(width: 700, height: latest.size.height)

    _ = model.reduce(.sizeSettled(1, wide, generation: first.generation), at: 3, config: config)
    let afterStale = model.layout.placements(at: 4).first { $0.window == 1 }?.target.width
    _ = model.reduce(.sizeSettled(1, wide, generation: latest.generation), at: 4, config: config)

    #expect(afterStale == latest.size.width)
    #expect(model.layout.placements(at: 5).first { $0.window == 1 }?.target.width == 700)
  }

  @Test func `a window its app keeps smaller than its tile is shown in the tile's middle`() throws {
    var model = world()
    _ = model.reduce(appear(1), at: 1, config: config)
    let asked = try #require(model.requestedSizes[1])
    let tile = try #require(model.shown(at: 1)[1]?.frame)

    _ = model.reduce(
      .sizeSettled(1, CGSize(width: 300, height: asked.size.height), generation: asked.generation),
      at: 2, config: config)

    #expect(
      model.shown(at: 2)[1]?.frame
        == CGRect(x: tile.midX - 150, y: tile.minY, width: 300, height: tile.height))
    #expect(model.requestedSizes[1] == asked)
  }
}

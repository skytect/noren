// The bar across the top of every screen, over the macOS menu bar: at the menu bar's own height,
// which macOS keeps shown, so AeroSpace keeps the windows below both, and the menu bar never
// slides about. It is opaque, painting what is behind it: the black over a busy screen, else the
// wallpaper as the desktop fills it.
//
// Left: the screen's workspaces that have windows, plus the one on screen; the focused one in the
// accent colour. Each shows its name, then the icons of the apps with windows on it (ChipLayout).
// A click switches; scrolling over them (a wheel, or two fingers on a trackpad, one step per
// swipe) steps to the next or previous one on that screen. Then AeroSpace's mode while it is not
// the main one.
//
// Right: a button for the macOS menu bar, the focused window's app icon, name and title (on the
// focused screen), the status items (Status) and the clock. A click on the button or the app
// takes the bar away from over the menu bar under it, until the pointer has left the top and no
// menu is open; on the clock it opens Notification Center (Clock); on an item it presses the
// macOS menu bar's own item on that screen (RealMenuBar), so macOS opens its popup, and when it
// cannot, does what the item says.
//
// Behind the windows, each screen whose workspace has tiled windows is black, the bar with it, so
// the gaps between them are; a workspace with none, or only floating ones, shows the whole
// wallpaper, the bar's items over it.
import AppKit
import NorenCore
import os

final class Bar: Part {
  private let log = Logger(subsystem: "local.noren", category: "bar")
  private let config: BarConfig
  private let aeroSpace: AeroSpaceClient
  private let stayPointer: (String) -> Void
  let colors: BarColors
  let clock: Clock
  let icons = AppIcons()
  let status: Status?
  private let realMenuBar = RealMenuBar()

  /// AeroSpace's state as the bar shows it; nil until first read.
  private(set) var state: BarState?
  /// AeroSpace as last read
  private var snapshot: AeroSpaceSnapshot?
  /// The focused window's title as last read, by AeroSpace's id of the window: read apart from the
  /// rest, as the window's app may take its time to give it
  private var title: (window: UInt32, text: String)?
  private(set) var mode = "main"
  private var screens: [BarScreen] = []
  /// Whether the bars are taken away from over the menu bar.
  private var uncovered = false
  /// This part's AeroSpace calls, in order
  private let calls = SerialQueue()
  private var refreshQueued = false
  /// Counts the workspaces shown before AeroSpace was asked (`show`): a reading begun before the
  /// latest is older than what the bar shows, and is dropped for a new one
  private var shownChanges = 0
  /// Brings the bars back over the menu bar once it is left alone.
  private var watch: MenuBarWatch?
  /// Reads AeroSpace again when the focused window's title changes.
  private var titles: TitleWatch?
  private var reportedNoHeight = false

  init(
    config: BarConfig, showsStatus: Bool, showsNotes: Bool, aeroSpace: AeroSpaceClient,
    stayPointer: @escaping (String) -> Void
  ) {
    self.config = config
    self.aeroSpace = aeroSpace
    self.stayPointer = stayPointer
    colors = BarColors(config)
    clock = Clock(configuredKey: config.notificationCenterKey)
    status = showsStatus ? Status(notes: showsNotes) : nil
  }

  func start() {
    status?.start { [unowned self] in redraw() }
    clock.start { [unowned self] in redraw() }
    WallpaperClock.observe { [unowned self] in showWallpapers(url: $0) }
    titles = TitleWatch { [unowned self] in readTitle(fresh: true) }
    watch = MenuBarWatch(
      inMenuBar: { [unowned self] in inMenuBar($0) }, cover: { [unowned self] in uncover(false) })
    buildScreens()
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated {
        buildScreens()
        refresh(fresh: true)
      }
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .bindingTriggered:
      return
    case .modeChanged(let mode):
      if let mode, mode != self.mode {
        self.mode = mode
        redraw()
      }
      return
    case .focusedWorkspaceChanged(let workspace, _):
      if let screen = state?.screen(receiving: workspace) { show(workspace, onScreen: screen) }
    case .connected:
      readMode()
    default:
      break
    }
    refresh()
  }

  // MARK: Actions from the bar's views

  /// Switches to `workspace` on screen `index`, showing it at once.
  func switchTo(_ workspace: String, onScreen index: Int) {
    guard state != nil else { return }
    show(workspace, onScreen: index)
    stayPointer(workspace)
    follow { aeroSpace in
      _ = try await aeroSpace.run(["workspace", workspace])
    }
  }

  /// Opens `item`'s popup from `screen`'s menu bar, under `x` in screen coordinates; else does
  /// its action.
  func open(_ item: StatusItem, under x: CGFloat, on screen: NSScreen) {
    Task {
      if let extra = item.menuExtra, await realMenuBar.press(extra, on: screen, under: x) {
        return
      }
      if let action = item.action { status?.perform(action) }
    }
  }

  /// Takes the bars away from over the menu bar at once, so the next click reaches it, or fades
  /// them back in. Ordered out, not made to ignore clicks: the window server can be late to take a
  /// change of that back, and a click then falls through the bar.
  func uncover(_ uncovered: Bool) {
    self.uncovered = uncovered
    for screen in screens {
      if uncovered {
        screen.panel.orderOut(nil)
      } else {
        screen.fadeIn()
      }
    }
    if uncovered { watch?.start() }
  }

  // MARK: Drawing

  /// Shows `workspace` on screen `index` before AeroSpace is asked again (BarState.show).
  private func show(_ workspace: String, onScreen index: Int) {
    guard var state else { return }
    state.show(workspace, onScreen: index)
    self.state = state
    shownChanges += 1
    redraw()
  }

  func redraw() {
    for screen in screens {
      screen.show(busy: state?.busyScreens.contains(screen.index) ?? false)
    }
  }

  private func showWallpapers(url: URL? = nil) {
    for screen in screens { screen.showWallpaper(url: url) }
  }

  private func buildScreens() {
    for screen in screens { screen.close() }
    let height = configuredHeight()
    screens = NSScreen.screens.enumerated().map { index, nsScreen in
      let screen = BarScreen(
        screen: nsScreen, index: index, minimumHeight: height, bar: self,
        busy: state?.busyScreens.contains(index) ?? false)
      if uncovered { screen.panel.orderOut(nil) }
      return screen
    }
  }

  /// The configured height; else none, so each screen's bar is its own menu bar's height.
  private func configuredHeight() -> CGFloat {
    if let height = config.height { return height }
    let menuBarShown = NSScreen.screens.contains { $0.frame.maxY > $0.visibleFrame.maxY }
    if !menuBarShown && !reportedNoHeight {
      reportedNoHeight = true
      Problems.report(
        "macOS hides the menu bar on every screen, so the bar has no height of its own; "
          + "set bar.height")
    }
    return 0
  }

  /// Whether `point`, in screen coordinates, is in some screen's menu bar.
  private func inMenuBar(_ point: NSPoint) -> Bool {
    screens.contains { screen in
      let bar = screen.panel.frame
      return (bar.minX...bar.maxX).contains(point.x) && (bar.minY...bar.maxY).contains(point.y)
    }
  }

  // MARK: Reading AeroSpace

  /// Runs `call` after this part's earlier AeroSpace calls; logs its failure.
  private func follow(_ call: @escaping (AeroSpaceClient) async throws -> Void) {
    calls.enqueue { [aeroSpace, log] in
      do {
        try await call(aeroSpace)
      } catch {
        log.error("\(error, privacy: .public)")
      }
    }
  }

  private func readMode() {
    follow { [unowned self] aeroSpace in
      let current = try await aeroSpace.run(["list-modes", "--current"])
      if let line = current.split(whereSeparator: \.isNewline).first { mode = String(line) }
      redraw()
    }
  }

  /// Reads AeroSpace's state afresh, once for the calls made before it starts.
  private func refresh(fresh: Bool = false) {
    guard !refreshQueued else { return }
    refreshQueued = true
    follow { [unowned self] aeroSpace in
      refreshQueued = false
      let changes = shownChanges
      let snapshot = try await aeroSpace.snapshot(fresh: fresh)
      // A workspace was shown meanwhile: this reading may be from before it, and would show the
      // one left again until the next
      guard changes == shownChanges else {
        log.debug("dropped a reading begun before a workspace was shown")
        return refresh()
      }
      self.snapshot = snapshot
      present()
      titles?.follow(pid: snapshot.focused?.pid)
      if let focused = snapshot.focusedId, title?.window != focused { readTitle(fresh: false) }
    }
  }

  private var titleTask: Task<Void, Never>?

  /// Reads the focused window's title, apart from the bar's other reads; `fresh` for a title that
  /// changed since the last.
  private func readTitle(fresh: Bool) {
    let expected = snapshot?.focusedId
    titleTask?.cancel()
    titleTask = Task { [unowned self, aeroSpace, log] in
      do {
        let text = try await aeroSpace.focusedTitle(fresh: fresh)
        guard !Task.isCancelled else { return }
        // Focus moved on meanwhile: its own reading follows
        guard let focused = try await aeroSpace.snapshot().focusedId,
          focused == expected, focused == snapshot?.focusedId
        else { return }
        title = (focused, text)
        present()
      } catch {
        if !Task.isCancelled {
          log.error("could not read the focused window's title: \(error, privacy: .public)")
        }
      }
    }
  }

  /// Shows the last snapshot, with the title read for its focused window, if it changes the bar.
  private func present() {
    guard let snapshot else { return }
    let text = title.flatMap { $0.window == snapshot.focusedId ? $0.text : nil } ?? ""
    let state = BarState(snapshot, focusedTitle: text)
    guard state != self.state else { return }
    self.state = state
    redraw()
  }
}

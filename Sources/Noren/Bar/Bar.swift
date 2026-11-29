// The bar across the top of every screen, over the macOS menu bar: at the menu bar's own height,
// which macOS keeps shown, so the windows stay below both, and the menu bar never slides about. It is opaque, painting what is behind it: the black over a busy screen, else the
// wallpaper as the desktop fills it.
//
// Left: the screen's workspaces, top first, without the empty one at the bottom unless it is shown
// (BarState); the focused one in the accent colour. Each shows its name if it has one, else its
// place on the display (the number Super+N goes to), then the icons of the apps with windows on it (ChipLayout). A click switches; scrolling over
// them (a wheel, or two fingers on a trackpad, one step per swipe) steps to the next or previous
// one on that screen. Then the key binding mode while it is not the main one.
//
// It draws the World's model (niri mode), once per revision: it asks no one, so it never shows a
// state older than the one the windows are in.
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
  private let config: BarConfig
  private let world: World
  let colors: BarColors
  let clock: Clock
  let icons = AppIcons()
  let status: Status?
  private let realMenuBar = RealMenuBar()

  /// The model as the bar shows it; nil until the first revision.
  private(set) var state: BarState?
  private(set) var mode = "main"
  private var screens: [BarScreen] = []
  /// Whether the bars are taken away from over the menu bar.
  private var uncovered = false
  /// Brings the bars back over the menu bar once it is left alone.
  private var watch: MenuBarWatch?
  private var reportedNoHeight = false

  init(config: BarConfig, showsStatus: Bool, world: World) {
    self.config = config
    self.world = world
    colors = BarColors(config)
    clock = Clock(configuredKey: config.notificationCenterKey)
    status = showsStatus ? Status() : nil
  }

  func start() {
    status?.start { [unowned self] in redraw() }
    clock.start { [unowned self] in redraw() }
    watch = MenuBarWatch(
      inMenuBar: { [unowned self] in inMenuBar($0) }, cover: { [unowned self] in uncover(false) })
    buildScreens()
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated {
        buildScreens()
        show(world.model)
      }
    }
    world.onRevision { [unowned self] model in show(model) }
  }

  // MARK: Actions from the bar's views

  /// Switches to the workspace keyed `workspace` (BarState's key: its WorkspaceID's number).
  func switchTo(_ workspace: String, onScreen index: Int) {
    guard let raw = UInt64(workspace) else { return }
    world.send(.focusWorkspace(WorkspaceID(raw)))
  }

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
    for screen in screens { cover(screen) }
    if uncovered { watch?.start() }
  }

  /// Shows `screen`'s bar over the menu bar, or takes it away while the menu bar is uncovered or
  /// a fullscreen column is shown there: niri draws a fullscreen window above its bar
  /// (monitor.rs `render_above_top_layer`).
  private func cover(_ screen: BarScreen) {
    let hides = uncovered || state?.fullscreenScreens.contains(screen.index) == true
    if hides {
      screen.panel.orderOut(nil)
    } else if !screen.panel.isVisible {
      screen.fadeIn()
    }
  }

  // MARK: Drawing

  /// Draws `model`.
  private func show(_ model: Model) {
    state = BarState(model: model, screens: NSScreen.indices)
    mode = model.mode
    redraw()
  }

  func redraw() {
    for screen in screens {
      screen.show(busy: state?.busyScreens.contains(screen.index) ?? false)
      cover(screen)
    }
  }

  private func buildScreens() {
    for screen in screens { screen.close() }
    let height = configuredHeight()
    screens = NSScreen.screens.enumerated().map { index, nsScreen in
      let screen = BarScreen(
        screen: nsScreen, index: index, minimumHeight: height, bar: self,
        busy: state?.busyScreens.contains(index) ?? false)
      cover(screen)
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
}

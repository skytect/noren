// What the bar shows of the World's model: each screen's workspace chips, the one on screen,
// which screens are busy (their workspace has tiled windows, so the bar and the gaps go black), and
// the focused app.

/// An app as the bar keys it: by bundle id, or by process for the rare app without one.
public enum AppKey: Hashable, Sendable {
  case bundle(String)
  case process(Int32)

  /// The key for an app with `bundleId` (nil or empty when it has none) and
  /// `pid`.
  public init(bundleId: String?, pid: Int32) {
    if let bundleId, !bundleId.isEmpty {
      self = .bundle(bundleId)
    } else {
      self = .process(pid)
    }
  }
}

/// The focused window's app and title, as the bar shows them.
public struct FocusedApp: Equatable, Sendable {
  public let key: AppKey
  public let name: String
  public let title: String

  public init(key: AppKey, name: String, title: String) {
    self.key = key
    self.name = name
    self.title = title
  }
}

/// What the bar shows of the model. Screens are numbered by their place in NSScreen.screens, from
/// 0. A workspace is known by a key, its WorkspaceID's number.
public struct BarState: Equatable, Sendable {
  /// Each screen's chips, its workspaces top first, without the empty one at the bottom unless it
  /// is shown.
  public let chips: [Int: [String]]
  /// What each chip shows: its workspace's name, or its place on its display from 1, the number
  /// Super+N goes to (niri's bar shows the same).
  public let labels: [String: String]
  /// The workspace on each screen.
  public let visible: [Int: String]
  /// The screens whose workspace has tiled windows.
  public let busyScreens: Set<Int>
  /// The screens showing a fullscreen column: its focused column is fullscreen.
  public let fullscreenScreens: Set<Int>
  /// The screen with keyboard focus.
  public let focusedScreen: Int?
  /// Each workspace's apps with windows on it, each once, tiles first, left to right.
  public let apps: [String: [AppKey]]
  /// A process of each app, to find its icon by.
  public let pids: [AppKey: Int32]
  public let focused: FocusedApp?

  /// The bar's state for `model`. `screens` numbers each display by its place in
  /// NSScreen.screens; a display without one has no bar. Windows in the special workspace add no
  /// app to a chip.
  public init(model: Model, screens: [DisplayID: Int]) {
    var chips: [Int: [String]] = [:]
    var labels: [String: String] = [:]
    var visible: [Int: String] = [:]
    var busy: Set<Int> = []
    var fullscreen: Set<Int> = []
    var apps: [String: [AppKey]] = [:]
    var pids: [AppKey: Int32] = [:]
    func add(_ window: WindowID, to key: String) {
      guard let window = model.windows[window], !window.special else { return }
      let app = AppKey(bundleId: window.bundleID, pid: window.pid)
      pids[app] = window.pid
      if !apps[key, default: []].contains(app) { apps[key, default: []].append(app) }
    }
    for display in model.layout.displays {
      guard let screen = screens[display.id] else { continue }
      for (index, workspace) in display.workspaces.enumerated() {
        let key = String(workspace.id.raw)
        let isShown = index == display.activeWorkspace
        for window in workspace.windows { add(window, to: key) }
        if isShown {
          visible[screen] = key
          if !workspace.isEmpty { busy.insert(screen) }
          if workspace.showsFullscreen { fullscreen.insert(screen) }
        }
        let isTrailingEmpty =
          index == display.workspaces.count - 1 && workspace.isEmpty && workspace.name == nil
        guard isShown || !isTrailingEmpty else { continue }
        chips[screen, default: []].append(key)
        labels[key] = workspace.name ?? String(index + 1)
      }
    }
    let focused = model.focusedWindow.flatMap { model.windows[$0] }.map { window in
      let key = AppKey(bundleId: window.bundleID, pid: window.pid)
      pids[key] = window.pid
      return FocusedApp(key: key, name: window.appName, title: window.title)
    }
    let layout = model.layout
    let focusedDisplay =
      layout.displays.indices.contains(layout.focusedDisplay)
      ? layout.displays[layout.focusedDisplay].id : nil
    self.chips = chips
    self.labels = labels
    self.visible = visible
    busyScreens = busy
    fullscreenScreens = fullscreen
    focusedScreen = focusedDisplay.flatMap { screens[$0] }
    self.apps = apps
    self.pids = pids
    self.focused = focused
  }

  /// The workspace `step` chips along from the one on `screen`, or nil past either end.
  public func workspace(steppingBy step: Int, onScreen screen: Int) -> String? {
    guard let keys = chips[screen], let shown = visible[screen],
      let index = keys.firstIndex(of: shown), keys.indices.contains(index + step)
    else { return nil }
    return keys[index + step]
  }
}

// The World's reducer: one Event into the next Model, and what to ask of apps. Pure and
// synchronous; the Layout places tiles and floating windows, this adds what is around it: which
// windows exist, the special, sticky and swallowed ones, focus, and the size requests that follow
// the Layout's targets.
import CoreGraphics

/// What the reducer is told rather than works out.
public struct WorldConfig: Equatable, Sendable {
  public var layout: LayoutOptions
  /// The width a new column opens at, by display name; others take `newColumnWidth`
  public var newColumnWidths: [String: ColumnWidth]
  public var newColumnWidth: ColumnWidth
  /// Workspaces named in noren.toml, top first, on every display
  public var namedWorkspaces: [String]
  /// Bundle ids of apps that quit when their last window is closed (`[close] quit-apps`)
  public var quitApps: [String]

  public init(
    layout: LayoutOptions = LayoutOptions(), newColumnWidths: [String: ColumnWidth] = [:],
    newColumnWidth: ColumnWidth = .proportion(0.5), namedWorkspaces: [String] = [],
    quitApps: [String] = []
  ) {
    self.layout = layout
    self.newColumnWidths = newColumnWidths
    self.newColumnWidth = newColumnWidth
    self.namedWorkspaces = namedWorkspaces
    self.quitApps = quitApps
  }

  /// The World's settings from noren.toml's `[layout]` and `[close]`.
  public init(_ config: Config) {
    var layout = LayoutOptions()
    layout.gaps = config.layout.gaps
    layout.presetWidths = config.layout.presetWidths
    self.init(
      layout: layout, newColumnWidths: config.layout.displays,
      newColumnWidth: config.layout.newColumnWidth, namedWorkspaces: config.layout.workspaces,
      quitApps: config.close.quitApps)
  }
}

extension Model {
  public init(config: WorldConfig) {
    self.init(layout: Layout(displays: [], options: config.layout))
  }

  /// Applies `event` at `now` (seconds, the clock the Layout's springs run on).
  public mutating func reduce(_ event: Event, at now: Double, config: WorldConfig) -> [Effect] {
    let before = self
    var effects: [Effect] = []
    switch event {
    case .windowAppeared(let facts): appear(facts, now: now)
    case .windowRetitled(let window, let title): windows[window]?.title = title
    case .appFocused(let window): focus(window, now: now)
    case .appTerminated(let pid):
      for window in windows.values where window.pid == pid { remove(window.id, now: now) }
    case .sizeRefused(let window, let minimum):
      // A tile its app keeps larger than laid out is never laid out smaller again (the Layout)
      let origin = windows[window]?.actual?.origin ?? .zero
      layout.apply(.observe(window, frame: CGRect(origin: origin, size: minimum)), at: now)
    case .observed(let fact): observe(fact, now: now)
    case .dockReady, .dockGone: break
    case .displays(let facts):
      layout.apply(
        .setDisplays(
          facts.map {
            DisplaySpec(
              id: $0.id, frame: $0.frame, workArea: $0.workArea,
              newColumnWidth: config.newColumnWidths[$0.id.raw] ?? config.newColumnWidth,
              namedWorkspaces: config.namedWorkspaces)
          }), at: now)
    case .command(let command): effects += perform(command, now: now, quitApps: config.quitApps)
    case .gesture(let gesture): track(gesture, now: now)
    }
    // A special window keeps focus while the special workspace is shown; otherwise the Layout's
    let keepsSpecial =
      focusedWindow.flatMap { windows[$0]?.special } == true && !specialShown.isEmpty
    if !keepsSpecial { focusedWindow = layout.focusedWindow }
    if focusedWindow != before.focusedWindow, let window = focusedWindow,
      event.isCommandOrGesture
    {
      effects.append(.focus(window))
    }
    effects += sizeRequests(at: now)
    if self != before { revision = before.revision + 1 }
    return effects
  }

  // MARK: Windows

  private mutating func appear(_ facts: WindowFacts, now: Double) {
    guard windows[facts.id] == nil else { return }
    var window = Window(
      id: facts.id, pid: facts.pid, bundleID: facts.bundleID, appName: facts.appName,
      title: facts.title, kind: facts.kind)
    window.actual = facts.frame
    windows[facts.id] = window
    switch facts.kind {
    case .tile: layout.apply(.open(facts.id), at: now)
    case .float: layout.apply(.open(facts.id, float: facts.frame.size), at: now)
    case .ignore: break
    }
  }

  private mutating func remove(_ id: WindowID, now: Double) {
    guard let window = windows.removeValue(forKey: id) else { return }
    layout.apply(.close(id), at: now)
    requestedSizes[id] = nil
    if focusedWindow == id { focusedWindow = nil }
    // A swallowed terminal comes back where its child was
    if let terminal = window.swallowed, windows[terminal] != nil {
      layout.apply(.open(terminal), at: now)
    }
  }

  private mutating func observe(_ fact: WindowFact, now: Double) {
    switch fact.kind {
    case .destroyed: remove(fact.window, now: now)
    case .moved, .resized:
      guard windows[fact.window] != nil else { return }
      windows[fact.window]?.actual = fact.frame
      if isPlaced(fact.window) { layout.apply(.observe(fact.window, frame: fact.frame), at: now) }
    case .created, .front, .tagsChanged: break
    }
  }

  private mutating func focus(_ id: WindowID, now: Double) {
    guard let window = windows[id] else { return }
    if isPlaced(id) {
      layout.apply(.activate(id), at: now)
    } else if window.special, let display = focusedDisplayID {
      specialShown.insert(display)
      focusedWindow = id
    }
  }

  // MARK: Commands

  private mutating func perform(_ command: Command, now: Double, quitApps: [String]) -> [Effect] {
    switch command {
    case .layout(let command): layout.apply(command, at: now)
    case .focusWindow(let window): focus(window, now: now)
    case .focusWorkspace(let workspace): show(workspace, now: now)
    case .moveWindowToWorkspace(let window, let workspace): move(window, to: workspace, now: now)
    case .toggleFloating(let window):
      if let window = window ?? focusedWindow { setFloating(window, !isFloating(window), now: now) }
    case .setFloating(let window, let floats): setFloating(window, floats, now: now)
    case .toggleSticky(let window):
      if let window = window ?? focusedWindow, windows[window] != nil {
        windows[window]?.sticky.toggle()
        if windows[window]?.sticky == true { setFloating(window, true, now: now) }
      }
    case .toggleSpecial:
      if let display = focusedDisplayID {
        if specialShown.contains(display) {
          specialShown.remove(display)
        } else {
          specialShown.insert(display)
        }
      }
    case .moveToSpecial(let window):
      if let window = window ?? focusedWindow, let special = windows[window]?.special {
        windows[window]?.special = !special
        layout.apply(special ? .open(window) : .close(window), at: now)
      }
    case .setSwallowed(let child, let terminal):
      windows[child]?.swallowed = terminal
      if let terminal { layout.apply(.close(terminal), at: now) }
    case .toggleOverview: overviewShown.toggle()
    case .setMode(let mode): self.mode = mode
    case .closeWindow(let window):
      guard let id = window ?? focusedWindow, let window = windows[id] else { break }
      let isLast = !windows.values.contains { $0.pid == window.pid && $0.id != id }
      if isLast, let app = window.bundleID, quitApps.contains(app) {
        return [.quit(pid: window.pid)]
      }
      return [.close(id)]
    }
    return []
  }

  private mutating func setFloating(_ id: WindowID, _ floats: Bool, now: Double) {
    guard let window = windows[id], isPlaced(id), floats != isFloating(id) else { return }
    layout.apply(.close(id), at: now)
    layout.apply(.open(id, float: floats ? window.actual?.size ?? .zero : nil), at: now)
    if floats { requestedSizes[id] = nil }
  }

  private mutating func move(_ id: WindowID, to workspace: WorkspaceID, now: Double) {
    // The Layout moves the focused window by index on the focused display: focus it there first
    guard isPlaced(id), let (d, w) = locate(workspace) else { return }
    layout.apply(.activate(id), at: now)
    guard layout.focusedDisplay == d else { return }
    layout.apply(.moveToWorkspace(w), at: now)
  }

  private mutating func show(_ workspace: WorkspaceID, now: Double) {
    guard let (d, w) = locate(workspace) else { return }
    if d != layout.focusedDisplay, let window = layout.displays[d].workspaces[w].activeWindow {
      layout.apply(.activate(window), at: now)
    } else if d == layout.focusedDisplay {
      layout.apply(.focusWorkspace(w), at: now)
    }
  }

  private mutating func track(_ gesture: Gesture, now: Double) {
    switch gesture {
    case .viewBegan: layout.apply(.beginViewGesture, at: now)
    case .viewMoved(let delta, let time): layout.trackView(delta: delta, at: time)
    case .viewEnded: layout.apply(.endViewGesture, at: now)
    case .workspaceBegan: layout.apply(.beginWorkspaceGesture, at: now)
    case .workspaceMoved(let delta, let time): layout.trackWorkspaces(delta: delta, at: time)
    case .workspaceEnded: layout.apply(.endWorkspaceGesture, at: now)
    case .overview: overviewShown.toggle()
    case .moveBegan(let window, let point): layout.apply(.beginMove(window, at: point), at: now)
    case .moveTracked(let point, let time): layout.trackMove(to: point, at: time)
    case .moveEnded: layout.apply(.endMove, at: now)
    case .resizeBegan(let window, let edges):
      layout.apply(.beginResize(window, edges: edges), at: now)
    case .resizeTracked(let delta, let time): layout.trackResize(by: delta, at: time)
    case .resizeEnded: layout.apply(.endResize, at: now)
    }
  }

  // MARK: Sizes

  /// Asks each tile once for each new target size. Floating windows keep the size their app
  /// gives them.
  private mutating func sizeRequests(at now: Double) -> [Effect] {
    var effects: [Effect] = []
    for placement in layout.placements(at: now) where !placement.isFloating {
      let size = placement.target.size
      guard requestedSizes[placement.window] != size else { continue }
      requestedSizes[placement.window] = size
      sizeGeneration += 1
      effects.append(.setSize(placement.window, size, generation: sizeGeneration))
    }
    return effects
  }

  // MARK: Where things are

  /// The workspace shown on the focused display
  public var shownWorkspace: WorkspaceID? {
    focusedDisplayID.flatMap { layout.shownWorkspace(on: $0) }
  }

  public var focusedDisplayID: DisplayID? {
    layout.displays.indices.contains(layout.focusedDisplay)
      ? layout.displays[layout.focusedDisplay].id : nil
  }

  /// The display and index of `workspace`
  public func locate(_ workspace: WorkspaceID) -> (display: Int, index: Int)? {
    for (d, display) in layout.displays.enumerated() {
      if let w = display.workspaces.firstIndex(where: { $0.id == workspace }) { return (d, w) }
    }
    return nil
  }

  /// Whether `workspace` is the one its display shows
  public func isShown(_ workspace: WorkspaceID) -> Bool {
    guard let (d, w) = locate(workspace) else { return false }
    return layout.displays[d].activeWorkspace == w
  }

  /// Whether the Layout places `window`, tiled or floating
  public func isPlaced(_ window: WindowID) -> Bool {
    layout.workspace(of: window) != nil
  }

  public func isTiled(_ window: WindowID) -> Bool {
    isPlaced(window) && !isFloating(window)
  }

  public func isFloating(_ window: WindowID) -> Bool {
    layout.placements(at: 0).contains { $0.window == window && $0.isFloating }
  }
}

extension Event {
  /// Focus noren changes itself, as against focus an app reports, which needs no asking
  fileprivate var isCommandOrGesture: Bool {
    switch self {
    case .command, .gesture: true
    default: false
    }
  }
}

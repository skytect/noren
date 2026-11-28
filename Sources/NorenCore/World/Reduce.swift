// The World's reducer: one Event into the next Model, and what to ask of apps. Pure and
// synchronous; the Layout does the tiling, this adds what is around it: which windows exist, the
// floating, special, sticky and swallowed ones, focus, and the size requests that follow the
// Layout's targets.
import CoreGraphics

/// What the reducer is told rather than works out.
public struct WorldConfig: Equatable, Sendable {
  public var layout: LayoutOptions
  /// The width a new column opens at, by display name; others take `newColumnWidth`
  public var newColumnWidths: [String: ColumnWidth]
  public var newColumnWidth: ColumnWidth
  /// Workspaces named in noren.toml, top first, on every display
  public var namedWorkspaces: [String]

  public init(
    layout: LayoutOptions = LayoutOptions(), newColumnWidths: [String: ColumnWidth] = [:],
    newColumnWidth: ColumnWidth = .proportion(0.5), namedWorkspaces: [String] = []
  ) {
    self.layout = layout
    self.newColumnWidths = newColumnWidths
    self.newColumnWidth = newColumnWidth
    self.namedWorkspaces = namedWorkspaces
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
    case .sizeRefused(let window, let minimum): windows[window]?.minimumSize = minimum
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
    case .command(let command): effects += perform(command, now: now)
    case .gesture(let gesture): track(gesture, now: now)
    }
    if !isFloatingFocus {
      focusedWindow = layout.focusedWindow ?? focusedWindow.flatMap(floatingIfAny)
    }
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
    case .tile:
      layout.apply(.open(facts.id), at: now)
    case .float:
      guard let workspace = shownWorkspace else { return }
      floating.append(Floating(window: facts.id, workspace: workspace))
      focusedWindow = facts.id
    case .ignore:
      break
    }
  }

  private mutating func remove(_ id: WindowID, now: Double) {
    guard let window = windows.removeValue(forKey: id) else { return }
    layout.apply(.close(id), at: now)
    floating.removeAll { $0.window == id }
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
    case .moved, .resized: windows[fact.window]?.actual = fact.frame
    case .created, .front, .tagsChanged: break
    }
  }

  private mutating func focus(_ id: WindowID, now: Double) {
    guard windows[id] != nil else { return }
    if isTiled(id) {
      layout.apply(.activate(id), at: now)
    } else if let float = floating.first(where: { $0.window == id }) {
      show(float.workspace, now: now)
    }
    focusedWindow = id
  }

  // MARK: Commands

  private mutating func perform(_ command: Command, now: Double) -> [Effect] {
    switch command {
    case .layout(let command):
      layout.apply(command, at: now)
      focusedWindow = layout.focusedWindow
    case .focusWindow(let window): focus(window, now: now)
    case .focusWorkspace(let workspace): show(workspace, now: now)
    case .moveWindowToWorkspace(let window, let workspace): move(window, to: workspace, now: now)
    case .toggleFloating(let window):
      if let window = window ?? focusedWindow {
        setFloating(window, !isFloating(window), now: now)
      }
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
        if special {
          windows[window]?.special = false
          layout.apply(.open(window), at: now)
        } else {
          layout.apply(.close(window), at: now)
          floating.removeAll { $0.window == window }
          windows[window]?.special = true
        }
      }
    case .setSwallowed(let child, let terminal):
      windows[child]?.swallowed = terminal
      if let terminal { layout.apply(.close(terminal), at: now) }
    case .toggleOverview: overviewShown.toggle()
    case .setMode(let mode): self.mode = mode
    case .closeWindow(let window):
      if let window = window ?? focusedWindow { return [.close(window)] }
    }
    return []
  }

  private mutating func setFloating(_ id: WindowID, _ floats: Bool, now: Double) {
    guard windows[id] != nil, floats != isFloating(id) else { return }
    if floats {
      let home = workspace(of: id) ?? shownWorkspace
      layout.apply(.close(id), at: now)
      if let home { floating.append(Floating(window: id, workspace: home)) }
      requestedSizes[id] = nil
      focusedWindow = id
    } else {
      floating.removeAll { $0.window == id }
      layout.apply(.open(id), at: now)
    }
  }

  private mutating func move(_ id: WindowID, to workspace: WorkspaceID, now: Double) {
    if let index = floating.firstIndex(where: { $0.window == id }) {
      floating[index].workspace = workspace
      return
    }
    // The Layout moves the focused window by index on the focused display: focus it there first
    guard isTiled(id), let (d, w) = locate(workspace) else { return }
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
    }
  }

  // MARK: Sizes

  /// Asks each tiled window once for each new target size.
  private mutating func sizeRequests(at now: Double) -> [Effect] {
    var effects: [Effect] = []
    for placement in layout.placements(at: now) {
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
    guard layout.displays.indices.contains(layout.focusedDisplay) else { return nil }
    let display = layout.displays[layout.focusedDisplay]
    return display.workspaces[display.activeWorkspace].id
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

  /// The workspace `window` is tiled in or floats over
  public func workspace(of window: WindowID) -> WorkspaceID? {
    if let float = floating.first(where: { $0.window == window }) { return float.workspace }
    for display in layout.displays {
      for workspace in display.workspaces where workspace.windows.contains(window) {
        return workspace.id
      }
    }
    return nil
  }

  /// Whether `workspace` is the one its display shows
  public func isShown(_ workspace: WorkspaceID) -> Bool {
    guard let (d, w) = locate(workspace) else { return false }
    return layout.displays[d].activeWorkspace == w
  }

  public func isTiled(_ window: WindowID) -> Bool {
    layout.displays.contains { $0.workspaces.contains { $0.windows.contains(window) } }
  }

  public func isFloating(_ window: WindowID) -> Bool {
    floating.contains { $0.window == window }
  }

  private var isFloatingFocus: Bool { focusedWindow.map(isFloating) ?? false }

  private func floatingIfAny(_ window: WindowID) -> WindowID? {
    isFloating(window) ? window : nil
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

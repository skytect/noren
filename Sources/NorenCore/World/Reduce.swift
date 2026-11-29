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
  /// Windows an app opens by itself go to its usual workspace (noren.toml's [placement])
  public var placesWindows: Bool

  public init(
    layout: LayoutOptions = LayoutOptions(), newColumnWidths: [String: ColumnWidth] = [:],
    newColumnWidth: ColumnWidth = .proportion(0.5), namedWorkspaces: [String] = [],
    quitApps: [String] = [], placesWindows: Bool = false
  ) {
    self.layout = layout
    self.newColumnWidths = newColumnWidths
    self.newColumnWidth = newColumnWidth
    self.namedWorkspaces = namedWorkspaces
    self.quitApps = quitApps
    self.placesWindows = placesWindows
  }

  /// The World's settings from noren.toml's `[layout]`, `[close]` and `[placement]`.
  public init(_ config: Config) {
    var layout = LayoutOptions()
    layout.gaps = config.layout.gaps
    layout.presetWidths = config.layout.presetWidths
    layout.centersSingleColumn = config.layout.alwaysCenterSingleColumn
    self.init(
      layout: layout, newColumnWidths: config.layout.displays,
      newColumnWidth: config.layout.newColumnWidth, namedWorkspaces: config.layout.workspaces,
      quitApps: config.close.quitApps, placesWindows: config.placement.enable)
  }
}

extension Model {
  /// A model of nothing yet, or of the `saved` layout and window `marks` until windows and
  /// displays are reported.
  public init(config: WorldConfig, saved: Layout? = nil, marks: [WindowID: WindowMarks] = [:]) {
    self.init(layout: saved ?? Layout(displays: [], options: config.layout))
    pendingMarks = marks
  }

  /// Applies `event` at `now` (seconds, the clock the Layout's springs run on).
  public mutating func reduce(_ event: Event, at now: Double, config: WorldConfig) -> [Effect] {
    let before = self
    var effects: [Effect] = []
    // Focus an app reported was macOS falling back from a closing window
    var fellBack = false
    switch event {
    case .windowAppeared(let facts): appear(facts, now: now, config: config)
    case .windowRetitled(let window, let title): windows[window]?.title = title
    case .windowClassified(let window, let kind): reclassify(window, as: kind, now: now)
    case .appFocused(let window): effects += reported(window, now: now)
    case .appTerminated(let pid):
      for window in windows.values where window.pid == pid { remove(window.id, now: now) }
    case .sizeSettled(let window, let size, let generation):
      settled(window, at: size, generation: generation, now: now)
    // The window server knows focus first: within milliseconds of a click or a Cmd-Tab, where an
    // app's own Accessibility notice can take a second (a Chromium app); appFocused stays for a
    // change the window server does not report
    case .observed(let fact) where fact.kind == .front: effects += reported(fact.window, now: now)
    case .observed(let fact):
      if fact.kind == .destroyed { fellBack = closing(fact.window, now: now) }
      observe(fact, now: now)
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
      placeStrays(now: now)
    case .clock:
      if let held = heldFocus, now >= held.until {
        heldFocus = nil
        focus(held.window, now: now)
      }
      if let due = layout.dragHoldDue, now >= due { layout.apply(.activateDragHold, at: now) }
    case .command(let command):
      heldFocus = nil
      leftFocus = nil
      effects += perform(command, now: now, quitApps: config.quitApps)
    case .gesture(let gesture):
      heldFocus = nil
      leftFocus = nil
      track(gesture, now: now)
    }
    // A window placed quietly takes focus as usual once its workspace is shown
    if !placedQuietly.isEmpty {
      let shown = Set(layout.displays.map { $0.workspaces[$0.activeWorkspace].id })
      placedQuietly = placedQuietly.filter { id in
        layout.workspace(of: id).map { !shown.contains($0) } ?? false
      }
    }
    // A special window keeps focus while the special workspace is shown; otherwise the Layout's
    let keepsSpecial =
      focusedWindow.flatMap { windows[$0]?.special } == true && !specialShown.isEmpty
    if !keepsSpecial { focusedWindow = layout.focusedWindow }
    if focusedWindow != before.focusedWindow, let window = focusedWindow {
      recent.focused(window, at: now)
    }
    // Focus is noren's to give when a key or gesture moved it, or the focused window closed: then
    // niri's neighbour takes it, never the window macOS falls back to, and an empty workspace
    // keeps keys from any window (niri `remove_column_by_idx`, scrolling.rs:1192-1275)
    let focusedClosed = before.focusedWindow.map { windows[$0] == nil } ?? false
    if focusedWindow != before.focusedWindow,
      event.isCommandOrGesture || focusedClosed || fellBack
    {
      heldFocus = nil
      if let window = focusedWindow {
        effects.append(.focus(window))
        askedFocus = FocusHold(window: window, until: now + FocusHold.lasts)
      } else {
        effects.append(.unfocus)
      }
    }
    effects += sizeRequests(at: now)
    var compared = before
    if case .observed(let fact) = event, fact.kind == .moved || fact.kind == .resized {
      compared.windows[fact.window]?.actual = windows[fact.window]?.actual
    }
    if self != compared { revision = before.revision + 1 }
    return effects
  }

  // MARK: Windows

  private mutating func appear(_ facts: WindowFacts, now: Double, config: WorldConfig) {
    guard windows[facts.id] == nil else { return }
    var window = Window(
      id: facts.id, pid: facts.pid, bundleID: facts.bundleID, appName: facts.appName,
      title: facts.title, kind: facts.kind)
    window.actual = facts.frame
    window.opened = createdUnseen.remove(facts.id) != nil
    let marks = pendingMarks.removeValue(forKey: facts.id) ?? WindowMarks()
    window.special = marks.special
    window.sticky = marks.sticky
    window.swallowed = marks.swallowed
    // A window its app opened by itself goes quietly to the app's usual workspace; one the person
    // opened, or one found already open, stays where it opens
    let asked = facts.bundleID.map { expected.take($0, at: now) } ?? false
    let usual =
      config.placesWindows && window.opened && !facts.personOpened && !asked
      ? usualWorkspace(ofApp: facts.pid) : nil
    windows[facts.id] = window
    // A special window, or a terminal a window still swallows, is in no workspace
    let swallowed = marks.swallowed.map { [$0] } ?? []
    for terminal in swallowed { layout.apply(.close(terminal), at: now) }
    if window.special || isSwallowed(facts.id) {
      layout.apply(.close(facts.id), at: now)
      return
    }
    if let usual,
      !layout.displays.contains(where: { $0.workspaces[$0.activeWorkspace].id == usual })
    {
      placedQuietly.insert(facts.id)
    }
    // One found already open stays on the display it is on
    let on = usual ?? (window.opened ? nil : shownWorkspace(holding: facts.frame))
    switch facts.kind {
    case .tile: layout.apply(.open(facts.id, on: on), at: now)
    case .float: layout.apply(.open(facts.id, float: facts.frame.size, on: on), at: now)
    case .ignore: break
    }
  }

  /// Takes a window's kind read again once settled, floating or tiling it to match. Its kind
  /// changing is the app's doing; had the person floated or tiled it meanwhile, it is already as
  /// the new kind says. A window noren ignores stays out of the Layout either way.
  private mutating func reclassify(_ id: WindowID, as kind: WindowKind, now: Double) {
    guard let old = windows[id]?.kind, old != kind, old != .ignore, kind != .ignore else {
      return
    }
    windows[id]?.kind = kind
    setFloating(id, kind == .float, now: now)
  }

  /// Whether a window, seen or not yet, swallows `id`.
  private func isSwallowed(_ id: WindowID) -> Bool {
    windows.values.contains { $0.swallowed == id }
      || pendingMarks.values.contains { $0.swallowed == id }
  }

  /// The workspace shown on the display under `frame`'s centre.
  private func shownWorkspace(holding frame: CGRect?) -> WorkspaceID? {
    frame.flatMap { layout.shownWorkspace(at: CGPoint(x: $0.midX, y: $0.midY)) }
  }

  /// Places every tiled or floating window the Layout has not: one that appeared before any
  /// display was known would otherwise stay hidden for good.
  private mutating func placeStrays(now: Double) {
    let swallowed = Set(windows.values.compactMap(\.swallowed))
    for window in windows.values.sorted(by: { $0.id < $1.id })
    where !window.special && !swallowed.contains(window.id) && !isPlaced(window.id) {
      let on = shownWorkspace(holding: window.actual)
      switch window.kind {
      case .tile: layout.apply(.open(window.id, on: on), at: now)
      case .float:
        layout.apply(.open(window.id, float: window.actual?.size ?? .zero, on: on), at: now)
      case .ignore, nil: break
      }
    }
  }

  /// The workspace holding most of app `pid`'s windows; special and swallowed windows count
  /// nowhere.
  private func usualWorkspace(ofApp pid: Int32) -> WorkspaceID? {
    let swallowed = Set(windows.values.compactMap(\.swallowed))
    return layout.usualWorkspace(
      of: windows.values.filter { $0.pid == pid && !$0.special && !swallowed.contains($0.id) }
        .map(\.id))
  }

  private mutating func remove(_ id: WindowID, now: Double) {
    createdUnseen.remove(id)
    placedQuietly.remove(id)
    guard let window = windows.removeValue(forKey: id) else { return }
    layout.apply(.close(id), at: now)
    requestedSizes[id] = nil
    if focusedWindow == id { focusedWindow = nil }
    recent.remove(id)
    if let open = switcher { switcher = open.filtered { $0 != id } }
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
      // A dragged window is where the drag puts it
      guard isPlaced(fact.window), !fact.echo, !follow(fact, now: now),
        layout.movingWindow != fact.window
      else { return }
      layout.apply(.observe(fact.window, frame: fact.frame), at: now)
    case .created:
      if windows[fact.window] != nil {
        windows[fact.window]?.opened = true
      } else {
        createdUnseen.insert(fact.window)
      }
    case .front: break
    }
  }

  /// Follows focus an app or the window server reports: a window placed quietly on a workspace
  /// not shown keeps it from no one, and focus goes back where it was.
  private mutating func reported(_ id: WindowID, now: Double) -> [Effect] {
    if let asked = askedFocus {
      if asked.window == id || now >= asked.until || windows[asked.window] == nil {
        askedFocus = nil
      } else if windows[id]?.pid == windows[asked.window]?.pid {
        return []
      }
    }
    if placedQuietly.contains(id) { return focusedWindow.map { [.focus($0)] } ?? [] }
    if fallsBack(to: id) {
      if heldFocus?.window != id { heldFocus = FocusHold(window: id, until: now + FocusHold.lasts) }
      return []
    }
    heldFocus = nil
    if let left = focusedWindow, left != id, windows[left]?.pid == windows[id]?.pid {
      leftFocus = FocusHold(window: left, until: now + FocusHold.lasts)
    }
    focus(id, now: now)
    return []
  }

  /// Before `id` leaves: when an app's own report took focus from it moments ago, that was macOS
  /// falling back as it closed, so focus goes back to it to leave as niri's does. True then.
  private mutating func closing(_ id: WindowID, now: Double) -> Bool {
    guard let left = leftFocus, left.window == id else { return false }
    leftFocus = nil
    guard now < left.until, isPlaced(id) else { return false }
    layout.apply(.activate(id), at: now)
    return true
  }

  /// Whether focus reported to `id` may be its app falling back from a closing window: `id` is on
  /// a workspace not shown, and the focused window, of the same app, is still known.
  private func fallsBack(to id: WindowID) -> Bool {
    guard let focused = focusedWindow, focused != id, let app = windows[focused]?.pid,
      windows[id]?.pid == app, isPlaced(id), let workspace = layout.workspace(of: id)
    else { return false }
    return !layout.displays.contains { $0.workspaces[$0.activeWorkspace].id == workspace }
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
    case .moveWindowToWorkspace(let window, let workspace):
      layout.apply(.moveWindow(window, to: workspace), at: now)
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
    case .toggleOverview: layout.apply(.toggleOverview, at: now)
    case .focusPreviousWindow(let sameApp):
      // niri input/mod.rs, FocusWindowPrevious: the most recent other window
      recent.commit()
      let app = focusedWindow.flatMap { windows[$0]?.pid }
      let previous = recent.ordered(switchable).first { window in
        window != focusedWindow && (!sameApp || app == nil || windows[window]?.pid == app)
      }
      if let previous { focus(previous, now: now) }
    case .switcher(let action): handleSwitcher(action, now: now)
    case .setMode(let mode): self.mode = mode
    case .expectWindow(let app): expected.expect(app, at: now)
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

  /// Every window focus can go to: the Layout's, then the special ones
  private var switchable: [WindowID] {
    layout.displays.flatMap(\.workspaces).flatMap(\.windows)
      + windows.values.filter(\.special).map(\.id).sorted()
  }

  /// niri's switcher keys (src/input/mod.rs:2679-2730, src/ui/mru.rs:954-1004).
  private mutating func handleSwitcher(_ action: SwitcherAction, now: Double) {
    switch action {
    case .step(let forward, let sameApp):
      if var open = switcher {
        if sameApp, let app = windows[open.pick]?.pid {
          open = open.filtered { windows[$0]?.pid == app } ?? open
        }
        open.step(forward: forward)
        switcher = open
        return
      }
      recent.commit()
      let app = focusedWindow.flatMap { windows[$0]?.pid }
      let listed = recent.ordered(switchable).filter { window in
        !sameApp || app == nil || windows[window]?.pid == app
      }
      guard !listed.isEmpty else { return }
      var open = Switcher(windows: listed, selected: 0, opened: now)
      // The first is the focused window, so the pick is the one before it; with nothing focused,
      // the first is already the one before
      if !(forward && focusedWindow == nil) { open.step(forward: forward) }
      switcher = open
    case .confirm:
      guard let open = switcher else { return }
      switcher = nil
      focus(open.pick, now: now)
    case .cancel: switcher = nil
    }
  }

  private mutating func setFloating(_ id: WindowID, _ floats: Bool, now: Double) {
    guard let window = windows[id], let workspace = layout.workspace(of: id),
      floats != isFloating(id)
    else { return }
    layout.apply(.close(id), at: now)
    layout.apply(
      .open(id, float: floats ? window.actual?.size ?? .zero : nil, on: workspace), at: now)
    if floats {
      requestedSizes[id] = nil
      windows[id]?.maximumSize = nil
    }
  }

  /// Shows `workspace` on its display, which takes focus, empty or not.
  private mutating func show(_ workspace: WorkspaceID, now: Double) {
    guard let (d, w) = locate(workspace) else { return }
    layout.focusedDisplay = d
    layout.apply(.focusWorkspace(w), at: now)
  }

  private mutating func track(_ gesture: Gesture, now: Double) {
    switch gesture {
    case .viewBegan(let point, let byPointer):
      layout.apply(.beginViewGesture(at: point, byPointer: byPointer), at: now)
    case .viewMoved(let delta, let time): layout.trackView(delta: delta, at: time)
    case .viewEnded: layout.apply(.endViewGesture, at: now)
    case .workspaceBegan(let point): layout.apply(.beginWorkspaceGesture(at: point), at: now)
    case .workspaceMoved(let delta, let time): layout.trackWorkspaces(delta: delta, at: time)
    case .workspaceEnded: layout.apply(.endWorkspaceGesture, at: now)
    case .overviewBegan: layout.apply(.beginOverviewGesture, at: now)
    case .overviewMoved(let delta, let time): layout.trackOverview(delta: delta, at: time)
    case .overviewEnded: layout.apply(.endOverviewGesture, at: now)
    case .moveBegan(let window, let point): layout.apply(.beginMove(window, at: point), at: now)
    case .moveTracked(let point, let time): layout.trackMove(to: point, at: time)
    case .moveEnded: layout.apply(.endMove, at: now)
    case .resizeBegan(let window, let edges): beginResize(window, edges: edges, now: now)
    case .resizeTracked(let delta, let time): layout.trackResize(by: delta, at: time)
    case .resizeEnded: layout.apply(.endResize, at: now)
    case .pressed(let point): press = Press(point: point)
    case .released:
      if press?.follows != nil { layout.apply(.endMove, at: now) }
      press = nil
    }
  }

  // MARK: Dragging

  /// Begins dragging `edges` of `window`, unless it is the second press on those edges in a double
  /// click: then a left or right edge toggles the column's full width, and a top or bottom edge
  /// gives the window an automatic height again, as niri does (src/input/mod.rs:3446-3480). A
  /// floating window has neither, and a third press begins a drag.
  private mutating func beginResize(_ window: WindowID, edges: ResizeEdges, now: Double) {
    let last = lastResize
    lastResize = isFloating(window) ? nil : ResizeStart(window: window, edges: edges, time: now)
    guard let last, lastResize != nil, last.window == window,
      now - last.time <= ResizeStart.doubleClick
    else {
      layout.apply(.beginResize(window, edges: edges), at: now)
      return
    }
    lastResize = nil
    let both = edges.intersection(last.edges)
    if !both.isDisjoint(with: [.left, .right]) {
      layout.apply(.activate(window), at: now)
      layout.apply(.toggleFullWidth, at: now)
    }
    if !both.isDisjoint(with: [.top, .bottom]) {
      layout.apply(.activate(window), at: now)
      layout.apply(.resetHeight, at: now)
    }
  }

  /// Follows a move the window server made of a window held by a press: its title bar is
  /// dragged, so the Layout moves it as niri's interactive move does, the pointer where the press
  /// holds it. False when the move is no such drag: the window was not still where the Layout put
  /// it, it changed size (an edge dragged), or the press is elsewhere.
  private mutating func follow(_ fact: WindowFact, now: Double) -> Bool {
    guard var press else { return false }
    if press.follows == fact.window {
      layout.trackMove(to: fact.frame.origin + press.grip, at: now)
      return true
    }
    guard press.follows == nil, layout.movingWindow == nil,
      let placed = layout.placements(at: now).first(where: { $0.window == fact.window }),
      placed.isVisible, placed.frame == placed.target,
      abs(fact.frame.width - placed.target.width) < 1,
      abs(fact.frame.height - placed.target.height) < 1,
      hypot(fact.frame.minX - placed.target.minX, fact.frame.minY - placed.target.minY) >= 2
    else { return false }
    // A finger's place is unknown: it holds the title bar, so its middle stands in
    let point = press.point ?? CGPoint(x: placed.target.midX, y: placed.target.minY + 10)
    guard placed.target.contains(point) else { return false }
    press.follows = fact.window
    press.grip = CGVector(dx: point.x - placed.target.minX, dy: point.y - placed.target.minY)
    self.press = press
    layout.apply(.beginMove(fact.window, at: point), at: now)
    layout.trackMove(to: fact.frame.origin + press.grip, at: now)
    return true
  }

  // MARK: Sizes

  /// Asks each tile once for each new target size, once its app has reported it: a layout read
  /// back after a restart places windows before their apps report them, and an ask then would
  /// reach no app. Floating windows keep the size their app gives them.
  private mutating func sizeRequests(at now: Double) -> [Effect] {
    var effects: [Effect] = []
    for placement in layout.placements(at: now)
    where !placement.isFloating && windows[placement.window] != nil {
      let size = placement.target.size
      guard requestedSizes[placement.window]?.size != size else { continue }
      sizeGeneration += 1
      let display = layout.displays.first { $0.id == placement.display }?.spec.workArea
      requestedSizes[placement.window] = SizeRequest(size: size, generation: sizeGeneration)
      effects.append(
        .setSize(
          placement.window, size, from: Self.sizingOrigin(placement.target, within: display),
          generation: sizeGeneration))
    }
    return effects
  }

  /// `target`'s top-left, moved as little as keeps it inside `area`, its display's work area: a
  /// tile on a workspace above or below the shown one is laid out off its display, over the next.
  public static func sizingOrigin(_ target: CGRect, within area: CGRect?) -> CGPoint {
    guard let area else { return target.origin }
    func inside(_ start: Double, _ length: Double, _ lower: Double, _ upper: Double) -> Double {
      min(max(start, lower), max(lower, upper - length))
    }
    return CGPoint(
      x: inside(target.minX, target.width, area.minX, area.maxX),
      y: inside(target.minY, target.height, area.minY, area.maxY))
  }

  /// Learns what a tile's app keeps it at, from the size it settled at after answering the latest
  /// ask: an answer to an older ask, or a size read before the app finished resizing, is how the
  /// window was, not what the app keeps. Larger than asked is the least the app keeps (the
  /// Layout's); smaller, the most, and the window is shown centred in its tile.
  private mutating func settled(
    _ window: WindowID, at size: CGSize, generation: UInt64, now: Double
  ) {
    guard let asked = requestedSizes[window], asked.generation == generation, isTiled(window)
    else { return }
    layout.apply(.kept(window, size: size), at: now)
    let slack = Committer.sizeSlack
    let smaller = (
      width: size.width < asked.size.width - slack, height: size.height < asked.size.height - slack
    )
    windows[window]?.maximumSize =
      smaller.width || smaller.height
      ? CGSize(
        width: smaller.width ? size.width : .greatestFiniteMagnitude,
        height: smaller.height ? size.height : .greatestFiniteMagnitude) : nil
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

extension CGPoint {
  fileprivate static func + (point: CGPoint, offset: CGVector) -> CGPoint {
    CGPoint(x: point.x + offset.dx, y: point.y + offset.dy)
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

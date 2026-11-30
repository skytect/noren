// The scrolling layout of every display, after niri's `Layout` (niri 0e0d706c src/layout/mod.rs):
// displays, each with a vertical stack of dynamic workspaces, each a strip of columns of tiles.
// It is a pure value. Commands change it at a time; it answers, for any time, where each window is
// shown and where it will settle. Nothing here touches a window.
//
// Motion has one rule. A command never makes a window jump: after it, each window's shown frame is
// where it was, and from there it glides to its new place on a spring that keeps any speed it had.
// The view and the workspace stack move on their own springs, and every window moves with them.
// That one rule stands in for niri's per-operation `animate_move_*_from` offsets.

import CoreGraphics
import Foundation

/// A direction for focus and moves.
public enum Direction: Equatable, Sendable {
  case left, right, up, down
}

/// What a move to another workspace or display takes along: niri's `move-window-to-...` and
/// `move-column-to-...` actions.
public enum Carried: Equatable, Sendable {
  case window, column
}

/// Everything that changes the layout, apart from the fingers moving during a swipe.
public enum LayoutCommand: Equatable, Sendable {
  /// The connected displays, their geometry and per-display settings. Workspaces of a display
  /// that left move to the first display, and go back when it returns.
  case setDisplays([DisplaySpec])
  /// A new window on the focused display, focused: a tile as a column right of focus, or, given
  /// `float`, a floating window of that size centred over the columns. Given `on`, a workspace
  /// other than the focused one (the app's usual one, `usualWorkspace(of:)`), it opens there
  /// quietly, and focus stays where it is. Given `opening`, a window its app just made, it plays
  /// the open animation once it is shown (Transaction.swift).
  case open(WindowID, float: CGSize? = nil, on: WorkspaceID? = nil, opening: Bool = false)
  case close(WindowID)
  /// What the window server reports about a window after it moved or resized: a floating window
  /// is now there, and a tile moves on from where it is; a tile shown larger than laid out has an
  /// app that will not go smaller, and is never laid out smaller again until its size is set
  /// afresh. A tile waiting for its app to take a size (`transaction`) is not yet anywhere new.
  case observe(WindowID, frame: CGRect)
  /// Focus `window` wherever it is, as when an app is activated.
  case activate(WindowID)
  /// Left and right between columns; up and down within a column, then to the workspace above or
  /// below.
  case focus(Direction)
  /// Column `index` from the left, or the last if there are fewer (niri `focus-column`, and
  /// `focus-column-first` and `-last`); from a floating window, back to the columns.
  case focusColumn(Int)
  /// Window `index` from the top of the focused column, or the bottom one if there are fewer (niri
  /// `focus-window-in-column`, `focus-window-top` and `-bottom`).
  case focusTile(Int)
  /// Left and right move the column; up and down move the window within its column, then to the
  /// workspace above or below, which focus follows.
  case move(Direction)
  /// The focused column `step` places along its workspace (niri `move-column-to-first` and
  /// `-last` move it to either end).
  case moveColumn(by: Int)
  /// The focused workspace `step` places up (negative) or down its display's stack, staying
  /// focused (niri `move-workspace-up` and `-down`).
  case moveWorkspace(by: Int)
  /// The focused window into the column on that side, or out of its column into a new one there.
  case consumeOrExpel(Direction)
  /// The top window of the column on the right to the bottom of the focused column; focus stays.
  case consumeIntoColumn
  /// The bottom window of the focused column out into a new column on its right; focus stays.
  case expelFromColumn
  /// The focused window trades places with the active window of the column that way (left or
  /// right), and focus follows it.
  case swapWindow(Direction)
  case cycleWidth(forward: Bool)
  case setWidth(ColumnWidth)
  /// The focused column to the working area's full width, or back to the width it had (niri
  /// `maximize-column`)
  case toggleFullWidth
  case setHeight(TileHeight)
  /// The focused window's height back to an even share (in a tabbed column, every window's).
  case resetHeight
  /// The focused column as wide as the space the other columns fully in view leave.
  case expandColumnToAvailableWidth
  case toggleTabbed
  case toggleFullscreen
  case centreColumn
  /// The columns fully in view centred together, as a group.
  case centreVisibleColumns
  /// Show workspace `index` (from the top) of the focused display.
  case focusWorkspace(Int)
  /// Show the workspace `step` places down the stack of the display under `at` (global), else
  /// the focused one, which takes focus (niri `focus-workspace-down-under-mouse`).
  case stepWorkspace(by: Int, at: CGPoint?)
  case focusNamedWorkspace(String)
  /// Show the workspace the focused display showed before this one.
  case focusPreviousWorkspace
  /// Names the focused workspace, which then stays when empty; nil takes its name away. A name
  /// another workspace has already is not given again.
  case nameWorkspace(String?)
  /// Focus display `index` (of `displays`).
  case focusDisplay(Int)
  /// Moves the focused window, or its whole column, to workspace `workspace` (from the top) of
  /// display `display`, or to the workspace that display shows when nil, and follows it there.
  /// From a floating window only the window goes.
  case moveTo(display: Int, workspace: Int?, Carried)
  /// Moves the focused window, or its column, to a new workspace just below or above the focused
  /// one, and follows it; below the last with windows, the empty one at the bottom is it.
  case moveToNewWorkspace(below: Bool, Carried)
  /// Moves the focused workspace to display `index`, below the workspace shown there, and follows
  /// it.
  case moveWorkspaceToDisplay(Int)
  /// Focus the display `point` (global) is on, as niri focuses the output under the pointer
  case focusDisplayContaining(CGPoint)
  /// Move a window to a workspace on any display, quietly: the workspaces shown and the focus
  /// stay as they are.
  case moveWindow(WindowID, to: WorkspaceID)
  /// Starts a view swipe on the workspace seen under `at` (global), or the focused one; its
  /// deltas are touchpad travel, or the pointer's points when `byPointer`.
  case beginViewGesture(at: CGPoint? = nil, byPointer: Bool = false)
  case endViewGesture
  /// Starts a workspace swipe on the display under `at` (global), or the focused one.
  case beginWorkspaceGesture(at: CGPoint? = nil)
  case endWorkspaceGesture
  /// Opens or closes the overview.
  case toggleOverview
  /// Fingers start opening or closing the overview; `trackOverview(delta:at:)` follows them.
  case beginOverviewGesture
  case endOverviewGesture
  /// A window dragged in the overview has been held over a workspace long enough
  /// (`dragHoldDue`): that workspace is shown and the overview closes.
  case activateDragHold
  /// Starts dragging `edges` of a tile with the mouse; `trackResize(by:)` follows it.
  case beginResize(WindowID, edges: ResizeEdges)
  case endResize
  /// Starts dragging a window held at `point` (global); `trackMove(to:at:)` follows it.
  case beginMove(WindowID, at: CGPoint)
  /// Lets go of the dragged window where the insert hint is.
  case endMove
  /// Moves the focused window between the columns and floating; during a drag, switches whether
  /// it lands floating.
  case toggleFloating
}

/// Where one window is.
public struct Placement: Equatable, Sendable {
  public let window: WindowID
  public let display: DisplayID
  public let workspace: WorkspaceID
  /// Where it is shown at the time asked, in global window-server coordinates.
  public let frame: CGRect
  /// Where it comes to rest.
  public let target: CGRect
  /// Whether it is on screen at the time asked: on its display and not a background tab.
  public let isVisible: Bool
  /// Whether it is on screen once everything settles.
  public let isTargetVisible: Bool
  /// Whether it floats over the columns; floating windows come after the tiles of their
  /// workspace, top last.
  public let isFloating: Bool
  /// Whether it is being dragged out of its place; it comes last, over everything.
  public let isMoving: Bool
  /// How far its open animation is, from 0 (held, not yet shown) towards 1; nil when it plays
  /// none.
  public let opening: Double?
}

/// The whole layout. It saves at rest (`Codable`): a layout read back shows every window where it
/// was headed, with nothing moving, so a noren restart shows nothing. Read back, it is given the
/// displays connected now (`setDisplays`) and told of windows that closed meanwhile.
public struct Layout: Equatable, Sendable, Codable {
  public internal(set) var displays: [Display] = []
  public internal(set) var focusedDisplay = 0
  public var options: LayoutOptions
  private var lastWorkspaceID: UInt64 = 0
  /// The workspace each display that left was showing, to show again when it is back.
  private var shownWhenGone: [DisplayID: WorkspaceID] = [:]
  /// A window being dragged. Not saved.
  var interactiveMove: InteractiveMove?
  /// The overview is open, or opening (Overview.swift). Not saved.
  public internal(set) var overviewOpen = false
  var overviewMotion = OverviewMotion.still
  /// The tiles waiting for their apps to take new sizes, and the motion held for them. Not saved.
  public internal(set) var transaction: Transaction?

  private enum CodingKeys: String, CodingKey {
    case displays, focusedDisplay, options, lastWorkspaceID, shownWhenGone
  }

  public init(displays specs: [DisplaySpec], options: LayoutOptions = LayoutOptions()) {
    self.options = options
    apply(.setDisplays(specs), at: 0)
  }

  /// The layout saved as `data` (a Layout as JSON), run with `options`, less the windows `isGone`
  /// says closed since it was saved.
  public init(saved data: Data, options: LayoutOptions, isGone: (WindowID) -> Bool) throws {
    self = try JSONDecoder().decode(Layout.self, from: data)
    self.options = options
    for window in displays.flatMap(\.workspaces).flatMap(\.windows) where isGone(window) {
      apply(.close(window), at: 0)
    }
  }

  /// The focused window: the one being dragged, else the focused workspace's, if it has any.
  public var focusedWindow: WindowID? {
    if let move = interactiveMove, move.lifted != nil { return move.window }
    guard !displays.isEmpty else { return nil }
    let display = focusedDisplayValue
    return display.workspaces[display.activeWorkspace].activeWindow
  }

  private var focusedDisplayValue: Display { displays[focusedDisplay] }

  /// The workspace `display` shows, or will show once a switch under way ends.
  public func shownWorkspace(on display: DisplayID) -> WorkspaceID? {
    guard let display = displays.first(where: { $0.id == display }) else { return nil }
    return display.workspaces[display.activeWorkspace].id
  }

  /// The workspace holding the most of `windows` (an app's other windows), where a window the
  /// app opens by itself belongs; nil when none of them is placed or two workspaces tie (main's
  /// UsualWorkspace rule).
  public func usualWorkspace(of windows: [WindowID]) -> WorkspaceID? {
    let counts = Dictionary(grouping: windows.compactMap { workspace(of: $0) }) { $0 }
      .mapValues(\.count)
    guard let most = counts.values.max() else { return nil }
    let usual = counts.filter { $0.value == most }.map(\.key)
    return usual.count == 1 ? usual[0] : nil
  }

  /// The workspace shown on the display that holds `point`, in window-server coordinates.
  public func shownWorkspace(at point: CGPoint) -> WorkspaceID? {
    displays.first { $0.spec.frame.contains(point) }.map { $0.workspaces[$0.activeWorkspace].id }
  }

  /// The tile being resized with the mouse, and the edges dragged.
  public var resizing: (window: WindowID, edges: ResizeEdges)? {
    for workspace in displays.flatMap(\.workspaces) {
      if let resize = workspace.resize { return (resize.window, resize.edges) }
    }
    return nil
  }

  /// The windows in fullscreen columns.
  public var fullscreenWindows: Set<WindowID> {
    Set(
      displays.flatMap(\.workspaces).flatMap(\.columns).filter(\.isFullscreen)
        .flatMap { $0.tiles.map(\.window) })
  }

  /// The workspace `window` is on, tiled or floating.
  public func workspace(of window: WindowID) -> WorkspaceID? {
    locate(window).map { displays[$0.display].workspaces[$0.workspace].id }
  }

  // MARK: Commands

  public mutating func apply(_ command: LayoutCommand, at now: Double) {
    // An observed frame is where the window really is, so it starts from there.
    var observed: (WindowID, CGRect)?
    if case .observe(let window, let frame) = command {
      expireTransaction(at: now)
      if transaction?.sizes[window] != nil { return }
      observed = (window, frame)
    }
    changing(at: now, observed: observed) { $0.perform(command, now: now) }
  }

  /// Makes a change and keeps every window shown where it was: the one rule of motion. Motion
  /// waits while tiles it gave new sizes have not taken them (`awaitSizes`).
  mutating func changing(
    at now: Double, observed: (WindowID, CGRect)? = nil, _ change: (inout Layout) -> Void
  ) {
    var before: [WindowID: CGRect] = [:]
    var sizes: [WindowID: CGSize] = [:]
    forEachWindow(at: now, settled: false) { _, _, placed in
      before[placed.window] = placed.shown(at: now)
      sizes[placed.window] = placed.frame.size
    }
    // An app that has the size laid out says nothing of how the tile is shown: the glide to that
    // size goes on from where it is, and only the place comes from the report
    if let (window, frame) = observed, let shown = before[window] {
      // Within the points apps round sizes to
      let asked = sizes[window].map {
        abs($0.width - frame.width) <= 2 && abs($0.height - frame.height) <= 2
      }
      before[window] = asked == true ? CGRect(origin: frame.origin, size: shown.size) : frame
    }
    change(&self)
    for index in displays.indices {
      if displays[index].needsTrailingEmpty {
        let id = makeWorkspaceID()
        displays[index].workspaces.append(Workspace(id: id, display: displays[index].id))
      }
      displays[index].removeEmptyWorkspaces()
    }
    keepContinuous(from: before, at: now)
    awaitSizes(from: sizes, at: now)
  }

  /// Follows the fingers or pointer of a view swipe, in the unit it began with, positive moving
  /// the view right (so content moves left).
  public mutating func trackView(delta: Double, at time: Double) {
    for d in displays.indices {
      for w in displays[d].workspaces.indices {
        displays[d].workspaces[w].trackView(delta: delta, at: time)
      }
    }
  }

  /// Follows the fingers of a workspace swipe: `delta` in touchpad travel, positive moving to
  /// the workspace below.
  public mutating func trackWorkspaces(delta: Double, at time: Double) {
    let zoom = overviewZoom(at: time)
    for d in displays.indices {
      displays[d].trackWorkspaces(delta: delta, at: time, zoom: zoom)
    }
  }

  /// Drops motion that has finished by `now` and the workspaces it left empty. Call once a frame;
  /// it changes nothing on screen.
  public mutating func advance(to now: Double) {
    expireTransaction(at: now)
    for index in displays.indices {
      displays[index].settle(at: now)
      displays[index].removeEmptyWorkspaces()
    }
    settleOverview(at: now)
  }

  public func isSettled(at now: Double) -> Bool {
    isOverviewSettled(at: now) && displays.allSatisfy { $0.isSettled(at: now) }
  }

  private mutating func makeWorkspaceID() -> WorkspaceID {
    lastWorkspaceID += 1
    return WorkspaceID(lastWorkspaceID)
  }

  func context(_ display: Int, _ now: Double) -> LayoutContext {
    LayoutContext(area: displays[display].area(gaps: options.gaps), options: options, now: now)
  }

  /// Runs `body` on the focused display's focused workspace.
  private mutating func withFocusedWorkspace(
    _ now: Double, _ body: (inout Workspace, LayoutContext) -> Void
  ) {
    guard !displays.isEmpty else { return }
    let context = context(focusedDisplay, now)
    let index = displays[focusedDisplay].activeWorkspace
    body(&displays[focusedDisplay].workspaces[index], context)
  }

  /// Runs `body` on the focused workspace's active column, if focus is on the columns.
  private mutating func withFocusedColumn(
    _ now: Double, _ body: (inout Workspace, LayoutContext) -> Void
  ) {
    withFocusedWorkspace(now) { workspace, context in
      guard !workspace.focusesFloating else { return }
      body(&workspace, context)
    }
  }

  func locate(_ window: WindowID) -> (display: Int, workspace: Int)? {
    for (d, display) in displays.enumerated() {
      for (w, workspace) in display.workspaces.enumerated()
      where workspace.columnIndex(of: window) != nil || workspace.floatingIndex(of: window) != nil {
        return (d, w)
      }
    }
    return nil
  }

  mutating func perform(_ command: LayoutCommand, now: Double) {
    switch command {
    case .setDisplays(let specs): setDisplays(specs)
    case .open(let window, let size, let on, let opening):
      guard !displays.isEmpty, locate(window) == nil, interactiveMove?.window != window else {
        return
      }
      var d = focusedDisplay
      var w = displays[d].activeWorkspace
      for (index, display) in displays.enumerated() {
        guard let on, let found = display.workspaces.firstIndex(where: { $0.id == on }) else {
          continue
        }
        (d, w) = (index, found)
      }
      let context = context(d, now)
      let width = displays[d].spec.newColumnWidth
      if let size {
        displays[d].workspaces[w].addFloating(window, size: size, context.area)
      } else {
        displays[d].workspaces[w].insert(.tile(Tile(window: window), width), context)
      }
      if opening { displays[d].workspaces[w].startOpening(window, at: now) }
    case .close(let window):
      if interactiveMove?.window == window { interactiveMove = nil }
      guard let (d, w) = locate(window) else { return }
      _ = displays[d].workspaces[w].remove(window, context(d, now))
    case .observe(let window, let frame):
      guard let (d, w) = locate(window) else { return }
      let origin = displays[d].spec.frame.origin
      displays[d].workspaces[w].placeFloating(
        window, at: frame.offsetBy(dx: -origin.x, dy: -origin.y))
      displays[d].workspaces[w].observeSize(window, frame.size, context(d, now))
    case .activate(let window):
      guard let (d, w) = locate(window) else { return }
      focusedDisplay = d
      displays[d].activateWorkspace(w, now: now, options: options)
      displays[d].workspaces[w].activate(window, context(d, now))
    case .focus(let direction): focus(direction, now: now)
    case .focusColumn(let index):
      // niri `focus_column` (workspace.rs:991-996, scrolling.rs:1610-1616)
      withFocusedWorkspace(now) { workspace, context in
        guard !workspace.columns.isEmpty else { return }
        workspace.focusesFloating = false
        workspace.activateColumn(min(max(index, 0), workspace.columns.count - 1), context)
      }
    case .focusTile(let index):
      // niri `focus_window_in_column` (scrolling.rs:1618-1624, 4916-4919)
      withFocusedColumn(now) { workspace, _ in workspace.focusTile(at: index) }
    case .move(let direction): move(direction, now: now)
    case .moveColumn(let step):
      guard !displays.isEmpty else { return }
      let d = focusedDisplay
      let w = displays[d].activeWorkspace
      guard !displays[d].workspaces[w].focusesFloating else { return }
      _ = displays[d].workspaces[w].moveColumn(by: step, context(d, now))
    case .moveWorkspace(let step):
      guard !displays.isEmpty else { return }
      displays[focusedDisplay].moveActiveWorkspace(by: step)
    case .consumeOrExpel(let direction):
      guard direction == .left || direction == .right else { return }
      withFocusedColumn(now) { $0.consumeOrExpel(left: direction == .left, $1) }
    case .consumeIntoColumn: withFocusedColumn(now) { $0.consumeIntoColumn($1) }
    case .expelFromColumn: withFocusedColumn(now) { $0.expelFromColumn($1) }
    case .swapWindow(let direction):
      guard direction == .left || direction == .right else { return }
      withFocusedColumn(now) { $0.swapWindow(left: direction == .left, $1) }
    case .cycleWidth(let forward):
      withFocusedColumn(now) { $0.cycleWidth(forward: forward, $1) }
    case .setWidth(let width): withFocusedColumn(now) { $0.setWidth(width, $1) }
    case .toggleFullWidth: withFocusedColumn(now) { $0.toggleFullWidth($1) }
    case .setHeight(let height): withFocusedColumn(now) { $0.setHeight(height, $1) }
    case .resetHeight: withFocusedColumn(now) { workspace, _ in workspace.resetHeight() }
    case .expandColumnToAvailableWidth:
      withFocusedColumn(now) { $0.expandColumnToAvailableWidth($1) }
    case .toggleTabbed: withFocusedColumn(now) { workspace, _ in workspace.toggleTabbed() }
    case .toggleFullscreen: withFocusedColumn(now) { $0.toggleFullscreen($1) }
    case .centreColumn: withFocusedColumn(now) { $0.centreColumn($1) }
    case .centreVisibleColumns: withFocusedColumn(now) { $0.centreVisibleColumns($1) }
    case .focusWorkspace(let index):
      guard !displays.isEmpty else { return }
      displays[focusedDisplay].activateWorkspace(index, now: now, options: options)
    case .focusPreviousWorkspace:
      // niri `switch_workspace_previous` (monitor.rs:1016-1041)
      guard !displays.isEmpty, let previous = displays[focusedDisplay].previousWorkspace,
        let index = displays[focusedDisplay].index(of: previous)
      else { return }
      displays[focusedDisplay].activateWorkspace(index, now: now, options: options)
    case .nameWorkspace(let name):
      // niri `set_workspace_name` and `unset_workspace_name` (mod.rs:4683-4740): a name in use is
      // not taken
      guard !displays.isEmpty else { return }
      if let name, displays.contains(where: { $0.workspaces.contains { $0.name == name } }) {
        return
      }
      let d = focusedDisplay
      displays[d].workspaces[displays[d].activeWorkspace].name = name
    case .stepWorkspace(let step, let point):
      guard !displays.isEmpty else { return }
      let d = point.map { display(at: $0) } ?? focusedDisplay
      focusedDisplay = d
      displays[d].activateWorkspace(displays[d].activeWorkspace + step, now: now, options: options)
    case .focusNamedWorkspace(let name):
      for (d, display) in displays.enumerated() {
        guard let w = display.workspaces.firstIndex(where: { $0.name == name }) else { continue }
        focusedDisplay = d
        displays[d].activateWorkspace(w, now: now, options: options)
        return
      }
    case .focusDisplay(let index):
      if displays.indices.contains(index) { focusedDisplay = index }
    case .moveTo(let display, let workspace, let carried):
      moveFocused(carried, toDisplay: display, workspace: workspace, now: now)
    case .moveWorkspaceToDisplay(let index): moveFocusedWorkspace(toDisplay: index, now: now)
    case .moveToNewWorkspace(let below, let carried):
      // niri `move_to_new_workspace` and `move_column_to_new_workspace` (mod.rs:2217-2310,
      // monitor.rs:415-447): nothing is made with nothing to move
      guard !displays.isEmpty, focusedWindow != nil else { return }
      let d = focusedDisplay
      let index = displays[d].activeWorkspace + (below ? 1 : 0)
      if index < displays[d].workspaces.count - 1 {
        displays[d].insert(Workspace(id: makeWorkspaceID(), display: displays[d].id), at: index)
      }
      moveFocused(carried, toDisplay: d, workspace: index, now: now)
    case .focusDisplayContaining(let point):
      if let target = displays.firstIndex(where: { $0.spec.frame.contains(point) }) {
        focusedDisplay = target
      }
    case .moveWindow(let window, let workspace):
      guard let (d, w) = locate(window),
        let td = displays.firstIndex(where: { $0.index(of: workspace) != nil }),
        let tw = displays[td].index(of: workspace), (d, w) != (td, tw),
        let removed = displays[d].workspaces[w].remove(window, context(d, now))
      else { return }
      displays[td].workspaces[tw].insert(removed, context(td, now))
    case .beginViewGesture(let point, let byPointer):
      guard !displays.isEmpty else { return }
      let (d, w) =
        point.flatMap { workspaceIndex(seenAt: $0, at: now) }
        ?? (focusedDisplay, displays[focusedDisplay].activeWorkspace)
      let scale = byPointer ? 1 / overviewZoom(at: now) : nil
      displays[d].workspaces[w].beginViewGesture(scale: scale, context(d, now))
    case .endViewGesture:
      for d in displays.indices {
        let context = context(d, now)
        for w in displays[d].workspaces.indices {
          displays[d].workspaces[w].endViewGesture(context)
        }
      }
    case .beginWorkspaceGesture(let point):
      guard !displays.isEmpty else { return }
      let d = point.map { display(at: $0) } ?? focusedDisplay
      displays[d].beginWorkspaceGesture(clamped: !overviewOpen, now: now)
    case .endWorkspaceGesture:
      let zoom = overviewZoom(at: now)
      for d in displays.indices {
        displays[d].endWorkspaceGesture(now: now, zoom: zoom, options: options)
      }
    case .toggleOverview: toggleOverview(now: now)
    case .beginOverviewGesture: beginOverviewGesture(now: now)
    case .endOverviewGesture: endOverviewGesture(now: now)
    case .activateDragHold: activateDragHold(now: now)
    case .beginResize(let window, let edges):
      guard let (d, w) = locate(window) else { return }
      displays[d].workspaces[w].beginResize(window, edges: edges, context(d, now))
    case .beginMove(let window, let point): beginMove(window, at: point, now: now)
    case .endMove: endMove(now: now)
    case .toggleFloating: toggleFloating(now: now)
    case .endResize:
      for d in displays.indices {
        let context = context(d, now)
        for w in displays[d].workspaces.indices { displays[d].workspaces[w].endResize(context) }
      }
    }
  }

  /// Follows the mouse during a drag begun with `beginResize`: `delta` is its distance from where
  /// the drag began. The tile and its neighbours follow 1:1, with no glide.
  public mutating func trackResize(by delta: CGSize, at time: Double) {
    for d in displays.indices {
      let context = context(d, time)
      for w in displays[d].workspaces.indices where displays[d].workspaces[w].resize != nil {
        displays[d].workspaces[w].trackResize(by: delta, context)
      }
    }
  }

  /// niri `focus_left`/`_right` and `focus_window_or_workspace_down`/`_up` (monitor.rs:813-823).
  private mutating func focus(_ direction: Direction, now: Double) {
    guard !displays.isEmpty else { return }
    let display = focusedDisplay
    let active = displays[display].activeWorkspace
    let context = context(display, now)
    // From a floating window, any direction goes back to the columns.
    if displays[display].workspaces[active].focusesFloating {
      displays[display].workspaces[active].focusesFloating = false
      return
    }
    switch direction {
    case .left: _ = displays[display].workspaces[active].focusColumn(by: -1, context)
    case .right: _ = displays[display].workspaces[active].focusColumn(by: 1, context)
    case .up, .down:
      let step = direction == .up ? -1 : 1
      if !displays[display].workspaces[active].focusTile(by: step) {
        displays[display].activateWorkspace(active + step, now: now, options: options)
      }
    }
  }

  /// niri `move_column_left`/`_right` and `move_down_or_to_workspace_down`/`_up`
  /// (monitor.rs:801-811).
  private mutating func move(_ direction: Direction, now: Double) {
    guard !displays.isEmpty else { return }
    let display = focusedDisplay
    let active = displays[display].activeWorkspace
    let context = context(display, now)
    let floats = displays[display].workspaces[active].focusesFloating
    switch direction {
    case .left: if !floats { _ = displays[display].workspaces[active].moveColumn(by: -1, context) }
    case .right: if !floats { _ = displays[display].workspaces[active].moveColumn(by: 1, context) }
    case .up, .down:
      let step = direction == .up ? -1 : 1
      if floats || !displays[display].workspaces[active].moveTile(by: step) {
        moveFocused(.window, toDisplay: display, workspace: active + step, now: now)
      }
    }
  }

  /// niri `move_to_workspace` and `move_column_to_workspace` (monitor.rs:835-986) within the
  /// focused display, `move_to_output` and `move_column_to_output` (mod.rs:3426-3567) to another:
  /// the focused window, or its column, goes to workspace `workspace` of display `target` (the one
  /// shown there when nil, the last if past it), focused, and the display shows it.
  private mutating func moveFocused(
    _ carried: Carried, toDisplay target: Int, workspace: Int?, now: Double
  ) {
    guard displays.indices.contains(target) else { return }
    let d = focusedDisplay
    let w = displays[d].activeWorkspace
    let tw = min(
      max(workspace ?? displays[target].activeWorkspace, 0),
      displays[target].workspaces.count - 1)
    guard (d, w) != (target, tw) else { return }
    if carried == .column, !displays[d].workspaces[w].focusesFloating,
      !displays[d].workspaces[w].columns.isEmpty
    {
      let source = displays[d].workspaces[w].activeColumn
      let column = displays[d].workspaces[w].removeColumn(source, context(d, now))
      displays[target].workspaces[tw].focusesFloating = false
      displays[target].workspaces[tw].addColumn(column, activate: true, context(target, now))
    } else {
      guard let window = displays[d].workspaces[w].activeWindow,
        let removed = displays[d].workspaces[w].remove(window, context(d, now))
      else { return }
      displays[target].workspaces[tw].insert(removed, context(target, now))
    }
    focusedDisplay = target
    displays[target].activateWorkspace(tw, now: now, options: options)
  }

  /// niri `move_workspace_to_output` (mod.rs:3569-3640, monitor.rs:710-762): the focused
  /// workspace leaves its display, the one above it shown there instead, and goes below the
  /// workspace display `target` shows, which then shows it. It belongs to that display from now.
  private mutating func moveFocusedWorkspace(toDisplay target: Int, now: Double) {
    guard displays.indices.contains(target) else { return }
    let d = focusedDisplay
    let w = displays[d].activeWorkspace
    guard target != d else {
      displays[d].workspaces[w].originalDisplay = displays[d].id
      return
    }
    var workspace = displays[d].workspaces.remove(at: w)
    if w > 0 { displays[d].activeWorkspace = w - 1 }
    displays[d].switching = .still
    workspace.originalDisplay = displays[target].id
    // Never below the empty workspace at the bottom
    let index = min(displays[target].activeWorkspace + 1, displays[target].workspaces.count - 1)
    displays[target].workspaces.insert(workspace, at: index)
    if index <= displays[target].activeWorkspace { displays[target].activeWorkspace += 1 }
    displays[target].switching = .still
    displays[target].activateWorkspace(index, now: now, options: options)
    focusedDisplay = target
  }

  /// The nearest display whose centre lies that way from the focused display's centre.
  public func display(toward direction: Direction) -> Int? {
    guard !displays.isEmpty else { return nil }
    let from = focusedDisplayValue.spec.frame
    let candidates = displays.indices.filter { index in
      let frame = displays[index].spec.frame
      switch direction {
      case .left: return frame.midX < from.minX
      case .right: return frame.midX > from.maxX
      case .up: return frame.midY < from.minY
      case .down: return frame.midY > from.maxY
      }
    }
    func distance(_ index: Int) -> Double {
      let frame = displays[index].spec.frame
      return hypot(frame.midX - from.midX, frame.midY - from.midY)
    }
    return candidates.min { distance($0) < distance($1) }
  }

  // MARK: Displays coming and going (niri mod.rs:759-940)

  private mutating func setDisplays(_ specs: [DisplaySpec]) {
    guard !specs.isEmpty else { return }
    let focusedID = displays.isEmpty ? nil : focusedDisplayValue.id
    let wanted = Set(specs.map(\.id))
    var orphans = displays.filter { !wanted.contains($0.id) }.flatMap {
      $0.workspaces.filter { !$0.isEmpty || $0.name != nil }
    }
    for display in displays where !wanted.contains(display.id) {
      shownWhenGone[display.id] = display.workspaces[display.activeWorkspace].id
    }
    var present = displays.filter { wanted.contains($0.id) }
    for spec in specs {
      if let index = present.firstIndex(where: { $0.id == spec.id }) {
        present[index].spec = spec
        continue
      }
      var homecoming = orphans.filter { $0.originalDisplay == spec.id }
      orphans.removeAll { $0.originalDisplay == spec.id }
      for index in present.indices {
        homecoming += present[index].takeWorkspaces { $0.originalDisplay == spec.id }
      }
      let existing = Set((present.flatMap(\.workspaces) + orphans + homecoming).compactMap(\.name))
      var named: [Workspace] = []
      for name in spec.namedWorkspaces where !existing.contains(name) {
        named.append(Workspace(id: makeWorkspaceID(), name: name, display: spec.id))
      }
      var display = Display(spec: spec, workspaces: named + homecoming)
      if let shown = shownWhenGone.removeValue(forKey: spec.id),
        let index = display.index(of: shown)
      {
        display.activeWorkspace = index
      }
      present.append(display)
    }
    displays = specs.compactMap { spec in present.first { $0.id == spec.id } }
    if !orphans.isEmpty { displays[0].adopt(orphans) }
    focusedDisplay = displays.firstIndex { $0.id == focusedID } ?? 0
  }

  // MARK: Where windows are

  /// A window where the layout puts it, before its own motion.
  struct Placed {
    var window: WindowID
    /// Global window-server coordinates.
    var frame: CGRect
    var motion: FrameMotion?
    /// When its open animation starts
    var opening: Double?
    var isBackgroundTab: Bool
    var isFloating: Bool
    var isMoving = false

    func shown(at time: Double) -> CGRect {
      motion?.offset(at: time).applied(to: frame) ?? frame
    }
  }

  /// Calls `body` with each window's laid-out global frame at `time`, tiles then floating
  /// windows: with the view and workspace stack where they are at `time`, or where they settle
  /// when `settled`.
  func forEachWindow(
    at time: Double, settled: Bool, _ body: (_ display: Int, _ workspace: Int, Placed) -> Void
  ) {
    for (d, display) in displays.enumerated() {
      let area = display.area(gaps: options.gaps)
      let top = settled ? Double(display.activeWorkspace) : display.renderIndex(at: time)
      let origin = display.spec.frame.origin
      for (w, workspace) in display.workspaces.enumerated() {
        let dx = origin.x
        let dy = origin.y + (Double(w) - top) * display.workspaceStride
        let offset = settled ? workspace.view.target : workspace.view.current(at: time)
        for laidOut in workspace.laidOutTiles(area, viewOffset: offset) {
          let placed = Placed(
            window: laidOut.tile.window, frame: laidOut.frame.offsetBy(dx: dx, dy: dy),
            motion: laidOut.tile.motion, opening: laidOut.tile.opening,
            isBackgroundTab: laidOut.isBackgroundTab, isFloating: false)
          body(d, w, held(placed, at: time))
        }
        for float in workspace.floating {
          let placed = Placed(
            window: float.window, frame: float.frame.offsetBy(dx: dx, dy: dy),
            motion: float.motion, opening: float.opening, isBackgroundTab: false, isFloating: true)
          body(d, w, held(placed, at: time))
        }
      }
    }
    guard let move = interactiveMove, let lifted = move.lifted else { return }
    let target = dropTarget(at: time)
    let placed = Placed(
      window: move.window, frame: move.frame(size: lifted.size, at: target.pointer), motion: nil,
      opening: nil, isBackgroundTab: false, isFloating: move.floats, isMoving: true)
    body(target.display, target.workspace, placed)
  }

  /// `placed`, following the pointer if it is held but has not left its place yet: as far as the
  /// pointer went, through the overview's zoom.
  private func held(_ placed: Placed, at time: Double) -> Placed {
    guard let move = interactiveMove, move.window == placed.window, move.lifted == nil else {
      return placed
    }
    let zoom = overviewZoom(at: time)
    var held = placed
    held.frame = placed.frame.offsetBy(
      dx: (move.pointer.x - move.start.x) / zoom, dy: (move.pointer.y - move.start.y) / zoom)
    return held
  }

  /// Gives each window that was already shown the motion that starts it where it was (niri
  /// animates resizes of under 10 points straight to the new size, mod.rs:93-94).
  private mutating func keepContinuous(from before: [WindowID: CGRect], at now: Double) {
    var laidOut: [WindowID: CGRect] = [:]
    forEachWindow(at: now, settled: false) { _, _, placed in laidOut[placed.window] = placed.frame }
    func motion(_ window: WindowID, _ previous: FrameMotion?) -> FrameMotion? {
      guard let old = before[window], let frame = laidOut[window] else { return previous }
      var delta = FrameDelta(from: frame, to: old)
      if abs(delta.width) < 10 { delta.width = 0 }
      if abs(delta.height) < 10 { delta.height = 0 }
      if delta.isNegligible && previous == nil { return nil }
      return FrameMotion(offset: delta, previous: previous, at: now, parameters: options.motion)
    }
    for d in displays.indices {
      for w in displays[d].workspaces.indices {
        for c in displays[d].workspaces[w].columns.indices {
          for t in displays[d].workspaces[w].columns[c].tiles.indices {
            let tile = displays[d].workspaces[w].columns[c].tiles[t]
            displays[d].workspaces[w].columns[c].tiles[t].motion = motion(tile.window, tile.motion)
          }
        }
        for f in displays[d].workspaces[w].floating.indices {
          let float = displays[d].workspaces[w].floating[f]
          displays[d].workspaces[w].floating[f].motion = motion(float.window, float.motion)
        }
      }
    }
  }

  /// Every window's place at `time`.
  /// Whether `a` and `b` share at least a point each way.
  private func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
    let overlap = a.intersection(b)
    return !overlap.isNull && overlap.width >= 1 && overlap.height >= 1
  }

  public func placements(at time: Double) -> [Placement] {
    var targets: [WindowID: CGRect] = [:]
    forEachWindow(at: time, settled: true) { _, _, placed in targets[placed.window] = placed.frame }
    var result: [Placement] = []
    forEachWindow(at: time, settled: false) { d, w, placed in
      let display = displays[d]
      let shown = placed.shown(at: time)
      let target = targets[placed.window] ?? placed.frame
      // Nothing clips a window to its display: one of a workspace sliding past another display
      // is hidden while it reaches onto it, or the window server takes it to that display. One
      // at rest on the workspace shown stays shown wherever it reaches.
      let resting =
        w == display.activeWorkspace
        && display.renderIndex(at: time) == Double(display.activeWorkspace)
      func onScreen(_ rect: CGRect) -> Bool {
        !placed.isBackgroundTab && overlaps(rect, display.spec.frame)
          && (resting
            || !displays.indices.contains { $0 != d && overlaps(rect, displays[$0].spec.frame) })
      }
      result.append(
        Placement(
          window: placed.window, display: display.id, workspace: display.workspaces[w].id,
          frame: shown, target: target, isVisible: onScreen(shown),
          isTargetVisible: w == display.activeWorkspace && onScreen(target),
          isFloating: placed.isFloating, isMoving: placed.isMoving,
          opening: placed.opening.flatMap {
            Opening.progress(from: $0, at: time, instant: options.motion.response == 0)
          }))
    }
    return result
  }
}

extension Display {
  /// Removes and returns the workspaces matching `predicate`, keeping focus on the one it was on
  /// or its nearest neighbour above.
  mutating func takeWorkspaces(where predicate: (Workspace) -> Bool) -> [Workspace] {
    let taken = workspaces.filter(predicate)
    guard !taken.isEmpty else { return [] }
    let focusedID = workspaces[activeWorkspace].id
    let focusedIndex = activeWorkspace
    workspaces.removeAll(where: predicate)
    switching = .still
    activeWorkspace = index(of: focusedID) ?? max(min(focusedIndex, workspaces.count) - 1, 0)
    return taken
  }

  /// Takes in workspaces from a display that left, above the empty one at the bottom (niri
  /// `append_workspaces`, monitor.rs:764-799).
  mutating func adopt(_ incoming: [Workspace]) {
    let emptyFocused = activeWorkspace == workspaces.count - 1
    if let last = workspaces.last, last.isEmpty && last.name == nil {
      workspaces.insert(contentsOf: incoming, at: workspaces.count - 1)
    } else {
      workspaces += incoming
    }
    if emptyFocused { activeWorkspace = workspaces.count - 1 }
    switching = .still
  }
}

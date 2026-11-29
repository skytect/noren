// Dragging a window to a new place: by its title bar, with the drag modifier, or by a finger on a
// touchscreen, after niri's interactive move (niri 0e0d706c src/layout/mod.rs:3966-4507,
// scrolling.rs:836-901 and 2527-2635). The caller turns whatever moves the window into a pointer
// point: the mouse, or, when the window server moves a window held by a finger or its title bar,
// the press point plus how far the window has gone.
//
// A drag starts in place: the window follows the pointer but keeps its place in the layout, so a
// press that barely moves changes nothing. Past `startDistance` it leaves the layout, its
// neighbours close up, and an insert hint shows where it would land: a new column in a gap, a
// place in a column, or nothing when it is set to float. Letting go puts it there and it glides
// into place.
//
// niri starts the drag with a rubber band (the window lags the pointer) up to 256 points. Here the
// window follows 1:1 from the first point, because macOS itself moves a window dragged by its
// title bar 1:1, and a band would fight it. The distance is shorter for the same reason.
//
// In the overview the pointer is where windows are seen, zoomed; the window lands on whichever
// workspace is seen under it, on any display, without that workspace being shown (niri
// mod.rs:4326-4327). Held at the top or bottom of the stack the workspaces scroll; held still over
// a workspace for `holdDelay`, that workspace is shown and the overview closes, the window still
// in hand. niri holds like this only for dragged data (mod.rs:2783-2840); noren does it for a
// dragged window too, the one thing dragged in its overview.

import CoreGraphics

/// Where a dragged window would land if let go now (niri `InsertPosition`, monitor.rs:131-135).
public enum InsertPosition: Equatable, Sendable {
  /// As a new column at this index.
  case newColumn(Int)
  /// In this column, at this tile index.
  case inColumn(column: Int, tile: Int)
  /// Floating over the columns, where it is.
  case floating
}

/// Where a dragged window would land, to draw for the person.
public struct InsertHint: Equatable, Sendable {
  public let display: DisplayID
  public let workspace: WorkspaceID
  public let position: InsertPosition
  /// In global window-server coordinates; nil when floating, as the window itself shows where.
  public let frame: CGRect?
}

/// A drag of a window in progress.
struct InteractiveMove: Equatable, Sendable {
  /// How far the pointer goes before the window leaves its place.
  static let startDistance = 48.0
  /// How long a dragged window is held over a workspace in the overview before that workspace is
  /// shown (niri's, from gnome-shell, mod.rs:2797).
  static let holdDelay = 0.75

  let window: WindowID
  /// Where the pointer is seen, global: through the overview's zoom when it is open
  let start: CGPoint
  var pointer: CGPoint
  /// Where in the window the pointer holds it, as a fraction of its size, so it stays under the
  /// pointer (niri `pointer_ratio_within_window`).
  let grip: CGPoint
  /// Whether it lands floating.
  var floats: Bool
  /// Out of the layout, once past `startDistance`.
  var lifted: Lifted?
  /// The workspace a lifted window is held over in the overview, and since when.
  var hold: Hold?

  struct Hold: Equatable, Sendable {
    var workspace: WorkspaceID
    var since: Double
  }

  struct Lifted: Equatable, Sendable {
    var size: CGSize
    /// The column width it had, for a new column.
    var width: ColumnWidth
    var tile: Tile?
    var float: FloatingWindow?
  }

  /// The window's frame for the pointer laid out at `pointer`.
  func frame(size: CGSize, at pointer: CGPoint) -> CGRect {
    CGRect(
      x: pointer.x - grip.x * size.width, y: pointer.y - grip.y * size.height,
      width: size.width, height: size.height)
  }

  var distance: Double { hypot(pointer.x - start.x, pointer.y - start.y) }
}

extension Workspace {
  /// The place nearest `point` (in the display's view) for a window let go there: the nearer of
  /// the closest gap between columns and the closest gap between tiles of the column under it
  /// (niri `insert_position`, scrolling.rs:836-901).
  func insertPosition(at point: CGPoint, _ context: LayoutContext) -> InsertPosition {
    guard !columns.isEmpty else { return .newColumn(0) }
    let area = context.area
    let xs = columnXs(area)
    let x = point.x + xs[activeColumn] + view.current(at: context.now) + area.gaps / 2
    let y = point.y + area.gaps / 2
    if x < 0 { return .newColumn(0) }
    let closestGap = xs.indices.min { abs(xs[$0] - x) < abs(xs[$1] - x) }!
    let column = xs.indices.last { xs[$0] <= x } ?? 0
    if column == columns.count { return .newColumn(closestGap) }
    let frames = columns[column].tileFrames(area)
    let tops: [(index: Int, y: Double)]
    if columns[column].isTabbed {
      let active = columns[column].activeTile
      tops = [(active, frames[active].minY), (active + 1, frames[active].maxY)]
    } else {
      tops =
        frames.enumerated().map { ($0.offset, $0.element.minY) }
        + [(frames.count, (frames.last?.maxY ?? 0) + area.gaps)]
    }
    let closestTile = tops.min { abs($0.y - y) < abs($1.y - y) }!
    return abs(xs[closestGap] - x) <= abs(closestTile.y - y)
      ? .newColumn(closestGap) : .inColumn(column: column, tile: closestTile.index)
  }

  /// The hint for `position`, in the display's view (niri `insert_hint_area`,
  /// scrolling.rs:2527-2635).
  func insertHintFrame(_ position: InsertPosition, _ context: LayoutContext) -> CGRect? {
    let area = context.area
    let gaps = area.gaps
    let xs = columnXs(area)
    let top = area.work.minY + gaps
    let height = area.work.height - 2 * gaps
    var frame: CGRect
    switch position {
    case .floating: return nil
    case .newColumn(let index):
      guard index <= columns.count else { return nil }
      if index == 0 || index == columns.count {
        frame = CGRect(x: xs[index], y: top, width: 300, height: height)
        if index == 0 && !columns.isEmpty { frame.origin.x -= 300 + gaps }
      } else {
        frame = CGRect(x: xs[index] - 150 - gaps / 2, y: top, width: 300, height: height)
      }
    case .inColumn(let c, let t):
      guard columns.indices.contains(c), t <= columns[c].tiles.count else { return nil }
      let column = columns[c]
      let frames = column.tileFrames(area)
      let y: Double
      let tall: Double
      if column.isTabbed {
        let active = frames[column.activeTile]
        (y, tall) = t <= column.activeTile ? (active.minY, 150) : (active.maxY - 150, 150)
      } else if t == 0 {
        (y, tall) = (frames[0].minY, 150)
      } else if t == frames.count {
        (y, tall) = (frames[t - 1].maxY - 150, 150)
      } else {
        (y, tall) = (frames[t].minY - gaps / 2 - 150, 300)
      }
      frame = CGRect(x: xs[c], y: y, width: column.resolvedWidth(area), height: tall)
    }
    if columns.isEmpty {
      // The first column of an empty workspace takes the view offset that fits it.
      let offset =
        Self.newViewOffset(
          viewX: area.work.minX, viewWidth: area.work.width, columnX: 0,
          columnWidth: frame.width, gaps: gaps) - area.work.minX
      frame.origin.x -= offset
    } else {
      frame.origin.x -= xs[activeColumn] + view.current(at: context.now)
    }
    return frame
  }

  /// Scrolls the view while a dragged window is held at `x` (in the display's view) near either
  /// edge of the working area, and stops it elsewhere.
  mutating func edgeScroll(pointerX x: Double, _ context: LayoutContext) {
    let area = context.area
    let now = context.now
    let width = area.work.width
    let inside = min(max(x - area.work.minX, 0), width)
    let zone = min(EdgeScroll.zone, width / 2)
    let depth =
      zone < 0.01
      ? 0
      : inside < zone
        ? -(zone - inside) / zone : width - inside < zone ? (zone - (width - inside)) / zone : 0
    guard depth != 0, !columns.isEmpty else {
      stopEdgeScroll(now)
      return
    }
    // The strip's bounds, against the active column (niri scrolling.rs:3236-3262)
    let xs = columnXs(area)
    let activeX = xs[activeColumn]
    let last = columns.count - 1
    let leftmost = -width - activeX
    let rightmost = xs[last] + columns[last].resolvedWidth(area) - area.work.minX - activeX
    let current = view.current(at: now)
    let since: Double
    if case .edgeScrolling(let scroll) = view {
      since = max(scroll.since, now)
    } else {
      since = now + EdgeScroll.delay
    }
    view = .edgeScrolling(
      EdgeScroll(
        from: current, since: since, speed: depth * EdgeScroll.maxSpeed,
        lower: min(leftmost, rightmost, current), upper: max(leftmost, rightmost, current)))
  }

  /// Stops an edge scroll where it has got to.
  mutating func stopEdgeScroll(_ now: Double) {
    if case .edgeScrolling(let scroll) = view { view = .still(scroll.value(at: now)) }
  }

  /// Puts a dragged tile in at `position`, focused.
  mutating func drop(
    _ tile: Tile, width: ColumnWidth, at position: InsertPosition, _ context: LayoutContext
  ) {
    focusesFloating = false
    switch position {
    case .newColumn(let index):
      let column = Column(tile: tile, width: width, presets: context.options.presetWidths)
      addColumn(column, at: min(index, columns.count), activate: true, context)
    case .inColumn(let c, let t):
      columns[c].insert(tile, at: min(t, columns[c].tiles.count))
      columns[c].activeTile = columns[c].index(of: tile.window)!
      activateColumn(c, context)
    case .floating: break
    }
  }
}

extension Layout {
  /// The window being dragged, while one is.
  public var movingWindow: WindowID? { interactiveMove?.window }

  /// The window the pointer holds: being dragged, or its edges being dragged.
  public var heldWindow: WindowID? {
    movingWindow
      ?? displays.lazy.flatMap(\.workspaces).compactMap { $0.resize?.window }.first
  }

  /// The display under `point`, or the focused one when none is.
  func display(at point: CGPoint) -> Int {
    displays.firstIndex { $0.spec.frame.contains(point) } ?? focusedDisplay
  }

  /// Where the dragged window would land if let go at `time`: the display under the pointer, the
  /// workspace seen under it there (the shown one when none is), and the pointer laid out, global
  /// and within that workspace's view.
  func dropTarget(at time: Double) -> (
    display: Int, workspace: Int, pointer: CGPoint, inWorkspace: CGPoint
  ) {
    let pointer = interactiveMove?.pointer ?? .zero
    let (d, laidOut) = laidOut(pointer, at: time)
    let w = workspaceIndex(seenAt: pointer, at: time)?.workspace ?? displays[d].activeWorkspace
    let origin = workspaceOrigin(d, w, at: time)
    return (d, w, laidOut, CGPoint(x: laidOut.x - origin.x, y: laidOut.y - origin.y))
  }

  /// Where the dragged window would land if let go now, once it has left its place; its frame is
  /// where the hint is seen.
  public func insertHint(at time: Double) -> InsertHint? {
    guard let move = interactiveMove, move.lifted != nil else { return nil }
    let target = dropTarget(at: time)
    let display = displays[target.display]
    let workspace = display.workspaces[target.workspace]
    let context = context(target.display, time)
    let position =
      move.floats ? .floating : workspace.insertPosition(at: target.inWorkspace, context)
    let origin = workspaceOrigin(target.display, target.workspace, at: time)
    let frame = workspace.insertHintFrame(position, context).map {
      overview(of: display, at: time).presented($0.offsetBy(dx: origin.x, dy: origin.y))
    }
    return InsertHint(
      display: display.id, workspace: workspace.id, position: position, frame: frame)
  }

  /// When a window dragged in the overview has been held over one workspace long enough for
  /// `activateDragHold`.
  public var dragHoldDue: Double? {
    interactiveMove?.hold.map { $0.since + InteractiveMove.holdDelay }
  }

  mutating func beginMove(_ window: WindowID, at point: CGPoint, now: Double) {
    // In the overview a window is seen while its workspace is, not only on the one shown
    guard interactiveMove == nil,
      let shown = placements(at: now).first(where: { $0.window == window }),
      shown.isVisible || overviewOpen
    else { return }
    let frame = shown.frame
    let laidOut = laidOut(point, at: now).point
    let grip = CGPoint(
      x: min(max((laidOut.x - frame.minX) / max(frame.width, 1), 0), 1),
      y: min(max((laidOut.y - frame.minY) / max(frame.height, 1), 0), 1))
    interactiveMove = InteractiveMove(
      window: window, start: point, pointer: point, grip: grip, floats: shown.isFloating)
  }

  /// Follows the pointer during a drag begun with `.beginMove`. The window follows 1:1; once
  /// past the start distance it leaves its place and its neighbours glide to close up.
  public mutating func trackMove(to point: CGPoint, at time: Double) {
    guard var move = interactiveMove else { return }
    move.pointer = point
    interactiveMove = move
    if move.lifted == nil && move.distance >= InteractiveMove.startDistance {
      changing(at: time) { layout in layout.lift(now: time) }
    }
    followEdges(at: time)
  }

  /// Scrolls the workspace under a lifted, tiling drag when the pointer is near its display's
  /// side edges, and in the overview the stack when near its top or bottom; stops every other
  /// edge scroll. A window held still over a workspace in the overview, nothing scrolling, starts
  /// the hold.
  private mutating func followEdges(at now: Double) {
    let move = interactiveMove
    let lifted = move?.lifted != nil
    let target = lifted ? dropTarget(at: now) : nil
    let zoom = overviewZoom(at: now)
    for d in displays.indices {
      if let move, let target, target.display == d, overviewOpen {
        displays[d].edgeScroll(at: move.pointer, zoom: zoom, now: now, options: options)
      } else {
        displays[d].stopEdgeScroll(now: now, options: options)
      }
      for w in displays[d].workspaces.indices {
        if let move, let target, !move.floats, (target.display, target.workspace) == (d, w) {
          let x = move.pointer.x - displays[d].spec.frame.minX
          displays[d].workspaces[w].edgeScroll(pointerX: x, context(d, now))
        } else {
          displays[d].workspaces[w].stopEdgeScroll(now)
        }
      }
    }
    guard var move = interactiveMove else { return }
    let scrolling = displays.contains {
      $0.isEdgeScrolling || $0.workspaces.contains { $0.view.isEdgeScrolling }
    }
    let over =
      overviewOpen && lifted && !scrolling
      ? workspace(seenAt: move.pointer, at: now) : nil
    if let over {
      if move.hold?.workspace != over { move.hold = .init(workspace: over, since: now) }
    } else {
      move.hold = nil
    }
    interactiveMove = move
  }

  /// Shows the workspace a dragged window has been held over and closes the overview; the drag
  /// goes on.
  mutating func activateDragHold(now: Double) {
    guard let hold = interactiveMove?.hold,
      let d = displays.firstIndex(where: { $0.index(of: hold.workspace) != nil }),
      let w = displays[d].index(of: hold.workspace)
    else { return }
    interactiveMove?.hold = nil
    displays[d].stopEdgeScroll(now: now, options: options)
    focusedDisplay = d
    displays[d].activateWorkspace(w, now: now, options: options)
    if overviewOpen { toggleOverview(now: now) }
  }

  /// Takes the dragged window out of its workspace.
  private mutating func lift(now: Double) {
    guard var move = interactiveMove, let (d, w) = locate(move.window),
      let shown = placements(at: now).first(where: { $0.window == move.window }),
      let removed = displays[d].workspaces[w].remove(move.window, context(d, now))
    else { return }
    switch removed {
    case .tile(let tile, let width):
      move.lifted = .init(size: shown.frame.size, width: width, tile: tile)
    case .floating(let float):
      let width = displays[d].spec.newColumnWidth
      move.lifted = .init(size: shown.frame.size, width: width, float: float)
    }
    interactiveMove = move
  }

  /// Lets go of the dragged window: back to its place if it never left it, else where the
  /// insert hint is, on the display under the pointer, which takes focus.
  /// In the overview, a window pressed and let go without leaving its place was clicked: it is
  /// focused and the overview closes (niri input/mod.rs:3428-3431).
  mutating func endMove(now: Double) {
    guard let move = interactiveMove else { return }
    let target = dropTarget(at: now)
    interactiveMove = nil
    followEdges(at: now)
    guard let lifted = move.lifted else {
      if overviewOpen {
        perform(.activate(move.window), now: now)
        toggleOverview(now: now)
      }
      return
    }
    let (d, w) = (target.display, target.workspace)
    focusedDisplay = d
    let origin = workspaceOrigin(d, w, at: now)
    let context = context(d, now)
    let frame = move.frame(size: lifted.size, at: target.pointer)
      .offsetBy(dx: -origin.x, dy: -origin.y)
    if move.floats {
      var float = lifted.float ?? FloatingWindow(window: move.window, frame: frame)
      float.frame = frame
      displays[d].workspaces[w].insertFloating(float, context.area)
      return
    }
    let tile = lifted.tile ?? Tile(window: move.window)
    let position = displays[d].workspaces[w].insertPosition(at: target.inWorkspace, context)
    displays[d].workspaces[w].drop(tile, width: lifted.width, at: position, context)
  }

  /// Switches the dragged window between landing floating and tiled, or, with no drag, moves the
  /// focused window between the columns and floating (niri `toggle_window_floating`).
  mutating func toggleFloating(now: Double) {
    if interactiveMove != nil {
      interactiveMove?.floats.toggle()
      followEdges(at: now)
      return
    }
    guard !displays.isEmpty else { return }
    let d = focusedDisplay
    let w = displays[d].activeWorkspace
    let context = context(d, now)
    guard let window = displays[d].workspaces[w].activeWindow,
      let shown = placements(at: now).first(where: { $0.window == window }),
      let removed = displays[d].workspaces[w].remove(window, context)
    else { return }
    switch removed {
    case .tile(let tile, _):
      let origin = displays[d].spec.frame.origin
      let frame = shown.target.offsetBy(dx: -origin.x, dy: -origin.y)
      displays[d].workspaces[w].insertFloating(
        FloatingWindow(window: tile.window, frame: frame), context.area)
    case .floating(let float):
      let width = displays[d].spec.newColumnWidth
      displays[d].workspaces[w].insert(.tile(Tile(window: float.window), width), context)
    }
  }
}
